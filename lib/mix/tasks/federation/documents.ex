defmodule Mix.Tasks.Federation.Documents do
  @shortdoc "Registers the Go client's scoped persisted documents in priv/federation/workload_documents.json"
  @moduledoc """
  Adds every persisted document in `go/client/generated/persisted-queries/queries.json` that a workload scope may run
  to the registry in `priv/federation/workload_documents.json`, keeping every entry it already has, so operators built
  with an older Go client keep working.  Run it whenever the Go client is regenerated (`make update-schema` does).

      mix federation.documents

  `--check` changes nothing and fails if any are missing, for CI.
  """
  use Mix.Task
  alias Console.Federation.Documents.Registry

  @impl Mix.Task
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [check: :boolean])
    config = Registry.load()
    registered = Registry.register(config, Registry.current())
    added = Map.keys(registered["documents"]) -- Map.keys(config["documents"])

    cond do
      added == [] -> Mix.shell().info("every scoped persisted document is registered")
      opts[:check] -> Mix.raise("#{length(added)} scoped persisted documents aren't registered, run `mix federation.documents`")
      true ->
        File.write!(Registry.path(), Registry.encode(registered))
        Mix.shell().info("registered #{length(added)} scoped persisted documents in #{Registry.path()}")
    end
  end
end
