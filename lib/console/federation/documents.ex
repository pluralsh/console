defmodule Console.Federation.Documents.Scanner do
  @moduledoc false

  @doc "The root fields of a document's operation"
  def root_fields(document) when is_binary(document) do
    with {:ok, body} <- operation_body(document),
      do: {:ok, scan_roots(body, 0, [], nil)}
  end

  # the selection set of the document's operation, the first top level `{ ... }` before any fragment definition
  defp operation_body(document) do
    case :binary.match(document, "{") do
      {start, _} ->
        rest = binary_part(document, start + 1, byte_size(document) - start - 1)
        {:ok, rest}
      :nomatch -> :error
    end
  end

  # collects the field names at depth 0 of a selection set, skipping arguments, aliases and nested selections
  defp scan_roots(<<"}", _::binary>>, 0, acc, pending), do: Enum.reverse(push(acc, pending))
  defp scan_roots(<<"{", rest::binary>>, depth, acc, pending), do: scan_roots(rest, depth + 1, push_at(acc, pending, depth), nil)
  defp scan_roots(<<"}", rest::binary>>, depth, acc, _), do: scan_roots(rest, depth - 1, acc, nil)
  defp scan_roots(<<"(", rest::binary>>, depth, acc, pending), do: scan_roots(skip_args(rest, 1), depth, push_at(acc, pending, depth), nil)
  defp scan_roots(<<":", rest::binary>>, depth, acc, _), do: scan_roots(rest, depth, acc, nil)
  # a spread hides which fields it selects, so a document with one at the root never matches a scope
  defp scan_roots(<<"...", rest::binary>>, 0, acc, _), do: scan_roots(rest, 0, ["..." | acc], nil)
  defp scan_roots(<<c, rest::binary>>, depth, acc, pending) when c in ~c"_" or c in ?a..?z or c in ?A..?Z or c in ?0..?9,
    do: scan_roots(rest, depth, acc, (pending || "") <> <<c>>)
  defp scan_roots(<<_, rest::binary>>, depth, acc, pending), do: scan_roots(rest, depth, push_at(acc, pending, depth), nil)
  defp scan_roots(<<>>, _, acc, pending), do: Enum.reverse(push(acc, pending))

  # an identifier followed by `:` is an alias, which `scan_roots` drops by resetting on `:`, so only a name which is
  # followed by something else at depth 0 is a field
  defp push_at(acc, pending, 0), do: push(acc, pending)
  defp push_at(acc, _, _), do: acc

  defp push(acc, nil), do: acc
  defp push(acc, name), do: [name | acc]

  defp skip_args(<<")", rest::binary>>, 1), do: rest
  defp skip_args(<<")", rest::binary>>, n), do: skip_args(rest, n - 1)
  defp skip_args(<<"(", rest::binary>>, n), do: skip_args(rest, n + 1)
  defp skip_args(<<_, rest::binary>>, n), do: skip_args(rest, n)
  defp skip_args(<<>>, _), do: <<>>
end

defmodule Console.Federation.Documents do
  @moduledoc """
  The only GraphQL documents a scoped workload (`Console.Federation.Workload`) may run.

  Scopes are checked on the root field a document asks for, but the objects that field returns have associations, and
  those are resolved for whoever is asking (a stack run's sentinel could ask `sentinelRunJob { cluster { ... } }`, the
  gateway `myCluster { service { contexts { secrets } } }`).  So a scoped workload can't send documents of its own: over
  HTTP it may only run the Go client's persisted documents (`go/client/generated/persisted-queries/queries.json`), named
  by `documentId` or sent verbatim (KAS sends `MyCluster` as text), and only those whose root fields its scopes cover.
  Over the websocket, which has no persisted documents, it may only run the exact subscriptions the operator's clients
  build (`@subscriptions`, pinned by tests on both sides).
  """

  @external_resource "go/client/generated/persisted-queries/queries.json"

  # the operations each scope may run, by root field
  @root_fields %{
    "stack_run.write" => ~w(stackRun updateStackRun completeStackRun updateRunStep addRunLogs),
    "sentinel_run_job.write" => ~w(sentinelRunJob updateSentinelRunJob),
    "agent_run.write" => ~w(agentRun updateAgentRun devboxAgentRunTurn createAgentMessage updateAgentMessage agentMessageOutput createAgentRunUpload),
    "cluster.self" => ~w(myCluster)
  }

  # built by deployment-operator's pkg/websocket with hasura/go-graphql-client, see its socket and agent_run tests
  @subscriptions %{
    "subscription{deployAgentNotification{resource,resourceId,kick}}" => "deployAgentNotification",
    "subscription ($id:ID!){agentRunDelta(id: $id){payload{id,status,approvedAt,headBranch,prompts{id,seq}}}}" => "agentRunDelta"
  }

  @subscription_scopes %{
    "deployAgentNotification" => ~w(stack_run.write sentinel_run_job.write agent_run.write),
    "agentRunDelta" => ~w(agent_run.write)
  }

  @persisted (
    File.read!("go/client/generated/persisted-queries/queries.json")
    |> Jason.decode!()
    |> Map.get("operations")
  )

  @allowed (
    for {hash, body} <- @persisted,
        {:ok, roots} = Console.Federation.Documents.Scanner.root_fields(body),
        roots != [],
        scopes = Enum.filter(Map.keys(@root_fields), fn scope -> Enum.all?(roots, &(&1 in Map.fetch!(@root_fields, scope))) end),
        scopes != [],
        into: %{},
        do: {hash, scopes}
  )

  @doc "The scopes allowed to run a persisted document, by its hash"
  @spec persisted_scopes(binary) :: [binary]
  def persisted_scopes(hash), do: Map.get(@allowed, hash, [])

  @doc "The Go client's hash of a document's text, the key of its persisted documents"
  @spec hash(binary) :: binary
  def hash(query), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, query), case: :lower)

  @doc """
  Whether a principal with `apis` may run an HTTP request naming `document_id` or carrying `query` verbatim.
  """
  @spec allowed_http?([binary], binary | nil, binary | nil) :: boolean
  def allowed_http?(apis, document_id, query)
  def allowed_http?(apis, id, _) when is_binary(id), do: covered?(apis, persisted_scopes(id))
  def allowed_http?(apis, nil, query) when is_binary(query), do: covered?(apis, persisted_scopes(hash(query)))
  def allowed_http?(_, _, _), do: false

  @doc "Whether a principal with `apis` may run a subscription document over the websocket"
  @spec allowed_subscription?([binary], binary) :: boolean
  def allowed_subscription?(apis, document) when is_binary(document) do
    case Map.fetch(@subscriptions, String.trim(document)) do
      {:ok, field} -> covered?(apis, Map.fetch!(@subscription_scopes, field))
      :error -> false
    end
  end
  def allowed_subscription?(_, _), do: false

  defp covered?(apis, scopes), do: Enum.any?(scopes, &(&1 in apis))
end

defmodule Console.Federation.Documents.Phase do
  @moduledoc """
  Refuses any websocket document a scoped workload may not run, see `Console.Federation.Documents`.  Runs right after
  `Absinthe.Phase.Init`, while the input is still the document's text.
  """
  use Absinthe.Phase
  alias Console.Federation.Documents
  alias Console.Schema.Cluster

  @impl Absinthe.Phase
  def run(%Absinthe.Blueprint{input: input} = blueprint, opts) do
    case opts[:context] do
      %{cluster: %Cluster{scopes: [_ | _] = scopes}} ->
        case Documents.allowed_subscription?(Enum.flat_map(scopes, &List.wrap(&1.apis)), source(input)) do
          true -> {:ok, blueprint}
          false -> {:error, [%{message: "token scopes not satisfied"}]}
        end
      _ -> {:ok, blueprint}
    end
  end

  defp source(%Absinthe.Language.Source{body: body}), do: body
  defp source(body) when is_binary(body), do: body
  defp source(_), do: nil

  @doc "The external websocket's pipeline, with this phase in it"
  def pipeline(schema, options) do
    schema
    |> Absinthe.Pipeline.for_document(options)
    |> Absinthe.Pipeline.insert_after(Absinthe.Phase.Init, {__MODULE__, options})
  end
end
