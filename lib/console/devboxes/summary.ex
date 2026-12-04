defmodule Console.Devboxes.Summary do
  @moduledoc """
  A short, AI-written account of what a devbox instance has been doing, so anyone opening it can tell at a glance.

  It's a summary of summaries: each thread's title is already the agent's one-line summary of that session, so the
  instance's summary is written from those (with each thread's stage and last activity), plus the instance's
  status, repositories, checkouts and pull requests, rather than from any transcript.  Rewritten by the cron once
  an instance's activity settles past its last summary, or on demand.
  """
  alias Console.{Devboxes, Repo}
  alias Console.AI.Provider
  alias Console.Schema.{DevboxInstance, DevboxInstanceSession, PullRequest, User}

  require Logger
  require Ecto.Query

  @preface """
  You are summarizing a cloud development box where coding agents work on behalf of an engineer.  You'll get the
  box's status, its repositories and branches, its pull requests, and its agent sessions: each with a title the
  agent wrote summarizing that session, where the session stands, and when it was last active.

  Write two to four plain sentences telling a teammate what this box has been working on, what came of it (pull
  requests, finished work) and what's still in flight or waiting on someone.  Lead with the overall goal, mention
  specifics (repositories, pull requests) by name, and favor recent activity.  No preamble, headings, lists or
  markdown: just the sentences.
  """

  # an instance's activity has to have been quiet this long before the cron rewrites its summary
  @settle_minutes 10
  # on-demand rewrites of a summary already newer than its activity are refused within this window
  @refresh_cooldown 60
  @max_threads 40
  @batch 50

  @doc """
  Rewrites an instance's summary for a user who can read it.  One already covering the latest activity, written
  within the last minute, is returned as is, so repeated clicks don't each cost a completion.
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
  Writes an instance's summary.  An instance without threads has nothing to summarize and is left alone.
  """
  @spec summarize(DevboxInstance.t) :: Devboxes.instance_resp
  def summarize(%DevboxInstance{} = inst) do
    inst = Repo.preload(inst, [:devbox, :threads, :pull_requests], force: true)
    started = DateTime.utc_now()
    with [_ | _] = threads <- visible_threads(inst),
         {:ok, text} when is_binary(text) <- Provider.completion([{:user, prompt(inst, threads)}], preface: @preface) do
      save(inst.id, String.trim(text), started)
    else
      [] -> {:ok, inst}
      {:ok, _} -> {:error, "the summarizer returned nothing"}
      err -> err
    end
  end

  @doc """
  Rewrites the summaries of instances whose activity has settled since they were last summarized.  A no-op
  without AI enabled.
  """
  @spec summarize_stale() :: :ok
  def summarize_stale() do
    case Provider.enabled?() do
      true ->
        DevboxInstance.unsummarized(Timex.shift(DateTime.utc_now(), minutes: -@settle_minutes))
        |> DevboxInstance.ordered(desc: :last_activity_at)
        |> Ecto.Query.limit(@batch)
        |> Repo.all()
        |> Task.async_stream(&summarize/1, max_concurrency: 5, timeout: :timer.minutes(2), on_timeout: :kill_task)
        |> Enum.each(fn
          {:ok, {:ok, _}} -> :ok
          {:ok, err} -> Logger.warning("failed to summarize a devbox instance: #{inspect(err)}")
          {:exit, reason} -> Logger.warning("summarizing a devbox instance exited: #{inspect(reason)}")
        end)
      false -> :ok
    end
  end

  defp ensure_enabled() do
    case Provider.enabled?() do
      true -> :ok
      false -> {:error, "AI isn't enabled for this console, so devbox summaries aren't available"}
    end
  end

  defp fresh?(%DevboxInstance{summarized_at: %DateTime{} = at} = inst) do
    Timex.after?(at, Timex.shift(DateTime.utc_now(), seconds: -@refresh_cooldown)) and
      (is_nil(inst.last_activity_at) or not Timex.after?(inst.last_activity_at, at))
  end
  defp fresh?(_), do: false

  # stamped with when summarizing started, so activity during the completion still counts as unsummarized
  defp save(id, text, at) do
    Devboxes.get_instance!(id)
    |> DevboxInstance.changeset(%{summary: text, summarized_at: at})
    |> Repo.update()
    |> Devboxes.notify(:update)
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
