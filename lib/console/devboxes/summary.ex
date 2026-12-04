defmodule Console.Devboxes.Summary do
  @moduledoc """
  A short, AI-written account of what a devbox instance has been doing, so anyone opening it can tell at a glance.

  It's a summary of summaries: each thread's title is already the agent's one-line summary of that session, so the
  instance's summary is written from those (with each thread's stage and last activity), plus the instance's
  status, repositories, checkouts and pull requests, rather than from any transcript.

  A thread's summary changing schedules its instance's (`next_summary_at`, see
  `DevboxInstanceSession.changeset/2`), and the `Console.Pipelines.DevboxSummary` pipeline rewrites the ones due
  that still have a thread changed since their last summary.  It can also be rewritten on demand.
  """
  use Console.Services.Base
  alias Console.Devboxes
  alias Console.AI.Provider
  alias Console.AI.Tools.DevboxSummary
  alias Console.Schema.{DevboxInstance, DevboxInstanceSession, PullRequest, User}

  @preface """
  You are summarizing a cloud development box where coding agents work on behalf of an engineer.  You'll get the
  box's status, its repositories and branches, its pull requests, and its agent sessions: each with a title the
  agent wrote summarizing that session, where the session stands, and when it was last active.

  Record two summaries with the tool.  The summary is two to four plain sentences telling a teammate what this box
  has been working on, what came of it (pull requests, finished work) and what's still in flight or waiting on
  someone: lead with the overall goal, mention specifics (repositories, pull requests) by name, and favor recent
  activity.  The short summary is one short sentence, under 100 characters, naming what the box is working on, to
  tell it apart in a list of boxes: no "this box", just the work (e.g. "Fixing the flaky ingest tests in console").
  Plain text for both: no preamble, headings, lists or markdown.
  """

  # on-demand rewrites of a summary that still covers every thread are refused within this window
  @refresh_cooldown 60
  # how long the pipeline holds an instance it's summarizing before another poll may pick it up again
  @claim_seconds 300
  @max_threads 40

  @doc """
  Rewrites an instance's summary for a user who can read it.  One still covering every thread, written within the
  last minute, is returned as is, so repeated clicks don't each cost a completion.
  """
  @spec summarize_instance(binary, User.t) :: Devboxes.instance_resp
  def summarize_instance(id, %User{} = user) do
    with {:ok, inst} <- Devboxes.fetch_instance(id, user),
         :ok <- ensure_enabled() do
      case fresh?(inst) do
        true -> {:ok, inst}
        false -> summarize(inst)
      end
    end
  end

  @doc """
  The instances the pipeline should summarize now; none without AI enabled.
  """
  @spec pollable(integer) :: [DevboxInstance.t]
  def pollable(limit) do
    case Provider.enabled?() do
      true ->
        DevboxInstance.summarizable()
        |> DevboxInstance.with_limit(limit)
        |> Repo.all()
      false -> []
    end
  end

  @doc """
  Summarizes an instance the pipeline picked up, holding it first so the next poll doesn't pick it up again while
  the completion runs.
  """
  @spec summarize_due(DevboxInstance.t) :: Devboxes.instance_resp
  def summarize_due(%DevboxInstance{} = inst) do
    with {:ok, inst} <- hold(inst),
      do: summarize(inst)
  end

  @doc """
  Writes an instance's summary.  An instance without titled threads has nothing to summarize: its summary is left
  as is, but it's marked summarized all the same, so it isn't picked up again until a thread changes.
  """
  @spec summarize(DevboxInstance.t) :: Devboxes.instance_resp
  def summarize(%DevboxInstance{} = inst) do
    inst = Repo.preload(inst, [:devbox, :threads, :pull_requests], force: true)
    started = DateTime.utc_now()
    with {:ok, summaries} <- write(inst, visible_threads(inst)),
      do: save(inst.id, summaries, started)
  end

  defp write(_, []), do: {:ok, nil}
  defp write(inst, threads) do
    case Provider.simple_tool_call([{:user, prompt(inst, threads)}], DevboxSummary, preface: @preface, client: :default) do
      {:ok, %DevboxSummary{summary: long, short_summary: short}} when is_binary(long) and is_binary(short) ->
        {:ok, %{summary: String.trim(long), short_summary: short |> String.trim() |> String.trim_trailing(".")}}
      {:ok, _} -> {:error, "the summarizer returned nothing"}
      err -> err
    end
  end

  defp ensure_enabled() do
    case Provider.enabled?() do
      true -> :ok
      false -> {:error, "AI isn't enabled for this console, so devbox summaries aren't available"}
    end
  end

  defp fresh?(%DevboxInstance{summarized_at: %DateTime{} = at} = inst) do
    Timex.after?(at, Timex.shift(DateTime.utc_now(), seconds: -@refresh_cooldown)) and not changed_since?(inst.id, at)
  end
  defp fresh?(_), do: false

  defp changed_since?(id, at) do
    DevboxInstanceSession.for_instance(id)
    |> DevboxInstanceSession.for_kind(:thread)
    |> DevboxInstanceSession.summary_changed_since(at)
    |> Repo.exists?()
  end

  defp hold(%DevboxInstance{} = inst) do
    inst
    |> DevboxInstance.changeset(%{next_summary_at: DateTime.add(DateTime.utc_now(), @claim_seconds, :second)})
    |> Repo.update()
  end

  # Stamped with when summarizing started, under the instance's lock: a summary started before the one already saved
  # is dropped rather than replacing it, and a thread that changed while the completion ran schedules the next one
  # (a change committed after this sees the cleared schedule and sets its own).
  defp save(id, summaries, started) do
    start_transaction()
    |> add_operation(:instance, fn _ -> {:ok, Repo.get!(DevboxInstance.with_lock(), id)} end)
    |> add_operation(:save, fn %{instance: inst} ->
      case superseded?(inst, started) do
        true -> {:ok, inst}
        false ->
          inst
          |> DevboxInstance.changeset(Map.merge(summary_attrs(summaries), %{summarized_at: started, next_summary_at: next(id, started)}))
          |> Repo.update()
      end
    end)
    |> execute(extract: :save)
    |> Devboxes.notify(:update)
  end

  defp superseded?(%DevboxInstance{summarized_at: %DateTime{} = at}, started), do: DateTime.after?(at, started)
  defp superseded?(_, _), do: false

  defp summary_attrs(nil), do: %{}
  defp summary_attrs(%{} = summaries), do: summaries

  defp next(id, started) do
    case changed_since?(id, started) do
      true -> DevboxInstance.next_summary_at()
      false -> nil
    end
  end

  defp visible_threads(%DevboxInstance{threads: threads}) do
    threads
    |> Enum.filter(& &1.status != :deleted && DevboxInstanceSession.display_title(&1))
    |> Enum.sort_by(&(&1.last_activity_at || &1.inserted_at), {:desc, DateTime})
    |> Enum.take(@max_threads)
  end

  defp prompt(%DevboxInstance{} = inst, threads) do
    [
      "Box: #{inst.name || inst.id}#{box_template(inst)}, currently #{inst.status}#{reason(inst)}.",
      "Last activity: #{timestamp(inst.last_activity_at)}.",
      repositories(inst),
      checkouts(inst),
      pull_requests(inst),
      "Agent sessions, most recent first:",
      Enum.map_join(threads, "\n", &thread/1)
    ]
    |> Enum.filter(& &1)
    |> Enum.join("\n\n")
  end

  defp box_template(%DevboxInstance{devbox: %{name: name}}) when is_binary(name), do: " (from the #{name} devbox)"
  defp box_template(_), do: ""

  defp reason(%DevboxInstance{status_reason: r}) when is_binary(r) and r != "", do: " (#{r})"
  defp reason(_), do: ""

  defp repositories(%DevboxInstance{repositories: [_ | _] = repos}), do: "Repositories: #{Enum.join(repos, ", ")}"
  defp repositories(_), do: nil

  defp checkouts(%DevboxInstance{checkouts: [_ | _] = checkouts}) do
    lines = Enum.map_join(checkouts, "\n", fn c ->
      "- #{c.name || c.path} on #{c.branch || "a detached head"}#{if c.dirty, do: " with uncommitted changes", else: ""}"
    end)
    "Checkouts:\n#{lines}"
  end
  defp checkouts(_), do: nil

  defp pull_requests(%DevboxInstance{pull_requests: [_ | _] = prs}) do
    lines = Enum.map_join(prs, "\n", fn %PullRequest{} = pr -> "- #{pr.title} (#{pr.status}): #{pr.url}" end)
    "Pull requests:\n#{lines}"
  end
  defp pull_requests(_), do: nil

  defp thread(%DevboxInstanceSession{} = t) do
    "- #{DevboxInstanceSession.display_title(t)} [#{stage(t)}, last active #{timestamp(t.last_activity_at || t.inserted_at)}]"
  end

  defp stage(t) do
    case DevboxInstanceSession.stage(t) do
      :needs_review -> "waiting on the user"
      :running -> "running"
      :completed -> "done"
    end
  end

  defp timestamp(%DateTime{} = at), do: DateTime.to_iso8601(DateTime.truncate(at, :second))
  defp timestamp(_), do: "never"
end
