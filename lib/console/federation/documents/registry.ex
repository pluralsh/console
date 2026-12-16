defmodule Console.Federation.Documents.Registry do
  @moduledoc """
  Reads and maintains `priv/federation/workload_documents.json`, the committed config behind
  `Console.Federation.Documents`:

    * `scopes`, the root fields each workload scope may ask for.
    * `subscriptions`, for each subscription a workload may open, the scopes allowed to and every document text an
      operator has ever built for it (matched exactly, the websocket has no persisted documents).
    * `documents`, every persisted document a scoped workload may send, keyed by the Go client's hash.  Operators, and
      the harness images built with them, run behind the console, so documents an older client generated have to keep
      working after the client changes: entries are only ever added, never removed, by `mix federation.documents`.

  Everything here is pure, so the allow-list can be compiled from it with no lookups at request time.
  """
  alias Console.Federation.Documents.Scanner

  @path "priv/federation/workload_documents.json"
  @queries "go/client/generated/persisted-queries/queries.json"

  @doc "The config's path, relative to the project root"
  def path, do: @path

  @doc "The Go client's generated persisted documents' path, relative to the project root"
  def queries_path, do: @queries

  @spec load(binary) :: map
  def load(path \\ @path), do: path |> File.read!() |> Jason.decode!()

  @doc "The Go client's current persisted documents, by hash"
  @spec current(binary) :: %{binary => binary}
  def current(path \\ @queries), do: path |> File.read!() |> Jason.decode!() |> Map.fetch!("operations")

  @doc "The Go client's hash of a document's text, the key of its persisted documents"
  @spec hash(binary) :: binary
  def hash(query), do: "sha256:" <> Base.encode16(:crypto.hash(:sha256, query), case: :lower)

  @doc """
  The scopes whose root fields cover every root field of `body`, empty for a document no scope may run (including any
  with a fragment spread at its root, which hides what it selects).
  """
  @spec scopes_for(map, binary) :: [binary]
  def scopes_for(%{"scopes" => scopes}, body) do
    case Scanner.root_fields(body) do
      {:ok, [_ | _] = roots} ->
        scopes
        |> Enum.filter(fn {_, fields} -> Enum.all?(roots, &(&1 in fields)) end)
        |> Enum.map(&elem(&1, 0))
        |> Enum.sort()
      _ -> []
    end
  end

  @doc "The documents among `documents` that some scope may run"
  @spec scoped(map, %{binary => binary}) :: %{binary => binary}
  def scoped(config, documents) do
    for {hash, body} <- documents, scopes_for(config, body) != [], into: %{}, do: {hash, body}
  end

  @doc "Adds the scoped documents among `documents` to the config's registry, keeping every entry it already has"
  @spec register(map, %{binary => binary}) :: map
  def register(%{"documents" => registered} = config, documents),
    do: %{config | "documents" => Map.merge(scoped(config, documents), registered)}

  @doc "The config as stable, pretty printed JSON, with every object's keys sorted, so diffs only show what changed"
  @spec encode(map) :: binary
  def encode(config), do: Jason.encode!(ordered(config), pretty: true) <> "\n"

  defp ordered(%{} = map) do
    map
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {k, v} -> {k, ordered(v)} end)
    |> Jason.OrderedObject.new()
  end
  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value
end
