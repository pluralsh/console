defmodule Console.AI.Workbench.MCP.AgentRunTool do
  @moduledoc "Structured outputs for the agent run bound to an authenticated devbox root thread."
  use Console.AI.Tools.Workbench.Base
  alias Console.AI.Tool
  alias Console.Deployments.Agents
  alias Console.Deployments.Pr.Review
  alias Console.Devboxes.AgentRuns
  alias Console.Schema.{AgentRun, User}

  embedded_schema do
    field :operation, :string
    field :instance_id, :binary_id
    field :session_id, :binary_id
    field :input, :map
  end

  @todos "fetchAgentRunTodos"
  @update "updateAgentRunTodos"
  @analysis "updateAgentRunAnalysis"
  @review "agentPrReview"
  @grades Map.new(~w(a b c d e f p0 p1 p2 p3)a, &{String.upcase(Atom.to_string(&1)), &1})
  @string %{"type" => "string", "pattern" => "\\S"}
  @line %{"type" => "integer", "minimum" => 1}

  def tools(%{user: user, instance_id: iid, session_id: sid}) when is_binary(iid) and is_binary(sid) do
    case current(iid, sid, user) do
      %AgentRun{} = run ->
        for op <- operations(run), do: %__MODULE__{operation: op, instance_id: iid, session_id: sid}
      _ -> []
    end
  end
  def tools(_), do: []

  defp current(iid, sid, %User{id: uid}) do
    case AgentRuns.run_for_thread(sid) do
      %AgentRun{runner_type: :devbox, devbox_instance_id: ^iid, user_id: ^uid, status: state} = run
        when state in [:pending, :running, :babysitting, :pending_approval] -> run
      _ -> nil
    end
  end
  defp current(_, _, _), do: nil

  defp operations(%AgentRun{mode: :review}), do: [@todos, @update, @analysis, @review]
  defp operations(_), do: [@todos, @update, @analysis]

  def name(%{operation: op}), do: op
  def description(%{operation: @todos}), do: "Read this run's current todo checklist."
  def description(%{operation: @update}), do: "Update the ordered todo checklist for this run."
  def description(%{operation: @analysis}), do: "Save this run's summary, detailed analysis, and bullet points."
  def description(%{operation: @review}), do: "Publish the review for this run's target pull request, including an A-F mergeability grade."

  def json_schema(%{operation: @todos}), do: object(%{}, [])
  def json_schema(%{operation: @update}) do
    todo = object(%{"title" => @string, "description" => @string, "done" => %{"type" => "boolean"}}, ~w(title description done))
    object(%{"todos" => array(todo)}, ["todos"])
  end
  def json_schema(%{operation: @analysis}) do
    object(%{"summary" => @string, "analysis" => @string, "bullets" => array(@string)}, ~w(summary analysis))
  end
  def json_schema(%{operation: @review}) do
    file = object(%{"filename" => @string, "summary" => @string}, ~w(filename summary))
    comment = object(%{
      "filename" => @string, "line" => @line, "endLine" => @line, "title" => @string,
      "body" => @string, "priority" => %{"enum" => ~w(P0 P1 P2 P3)}
    }, ~w(filename line title body priority))
    object(%{
      "url" => @string, "summary" => @string, "confidence" => %{"enum" => ~w(A B C D E F)},
      "confidenceComment" => @string, "files" => array(file), "comments" => Map.put(array(comment), "maxItems", 3)
    }, ~w(url summary confidence confidenceComment))
  end

  defp object(props, required), do: %{"type" => "object", "properties" => props, "required" => required, "additionalProperties" => false}
  defp array(items), do: %{"type" => "array", "items" => items}

  def changeset(tool, args) do
    cs = cast(tool, %{input: args}, [:input])
    case tool |> json_schema() |> ExJsonSchema.Schema.resolve() |> ExJsonSchema.Validator.validate(args) do
      :ok -> cs
      {:error, errors} -> add_error(cs, :input, inspect(errors))
    end
  end

  def implement(%{operation: op, instance_id: iid, session_id: sid, input: input}) do
    user = Tool.actor()
    with %AgentRun{} = run <- current(iid, sid, user),
         true <- op in operations(run) do
      execute(op, input, run, user)
    else
      _ -> {:error, "this devbox thread cannot update the requested agent run"}
    end
  end

  defp execute(@todos, _, run, _), do: {:ok, %{todos: Enum.map(run.todos, &Map.take(&1, [:title, :description, :done]))}}
  defp execute(@update, %{"todos" => todos}, run, user) do
    with {:ok, updated} <- Agents.update_todos(todos, run.id, user), do: execute(@todos, nil, updated, user)
  end
  defp execute(@analysis, attrs, run, user) do
    with {:ok, _} <- Agents.update_analysis(attrs, run.id, user), do: {:ok, %{success: true}}
  end
  defp execute(@review, %{"url" => url} = attrs, %AgentRun{followup_pr_url: url} = run, user) do
    with true <- Enum.all?(attrs["comments"] || [], &valid_lines?/1),
         {:ok, pr} <- Agents.agent_pr_review(review(attrs), run.id, user) do
      {:ok, %{success: true, pullRequestUrl: pr.url}}
    else
      false -> {:error, "endLine cannot precede line"}
      err -> err
    end
  end
  defp execute(@review, _, _, _), do: {:error, "review URL must match the run's target pull request"}

  defp valid_lines?(%{"line" => line, "endLine" => last}), do: last >= line
  defp valid_lines?(_), do: true

  defp review(attrs) do
    Review.new(%{
      url: attrs["url"], summary: attrs["summary"], confidence_comment: attrs["confidenceComment"],
      confidence: enum_atom(attrs["confidence"]),
      files: Enum.map(attrs["files"] || [], &%{filename: &1["filename"], summary: &1["summary"]}),
      comments: Enum.map(attrs["comments"] || [], &%{filename: &1["filename"], line: &1["line"], end_line: &1["endLine"],
        title: &1["title"], body: &1["body"], priority: enum_atom(&1["priority"])})
    })
  end

  defp enum_atom(value), do: Map.fetch!(@grades, value)
end
