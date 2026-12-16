defmodule Console.SecretStore.Provider do
  @moduledoc """
  A managed secret backend.  `fetch/2` returns the raw payload of the named secret (a json document, or an already
  decoded map), authenticating with the pod's federated workload identity through the provider's sdk.

  `opts` carries the optional `SECRET_STORE_*` settings (`:region`, `:project`, `:vault_url`, `:address`, `:role`,
  `:auth_path`, `:namespace`), nil when unset.
  """
  @callback fetch(name :: binary, opts :: map) :: {:ok, binary | map} | {:error, term}

  @doc "The apps a provider's sdk needs running, since secrets are fetched in runtime.exs before the console boots"
  @callback apps() :: [atom]

  @doc "Tesla adapter for sdks built on tesla, mint verifies tls against the system/castore bundle"
  def tesla_adapter(), do: Application.get_env(:console, :secret_store_tesla_adapter, {Tesla.Adapter.Mint, []})

  def read_file(path) do
    case File.read(path) do
      {:ok, contents} -> {:ok, String.trim(contents)}
      {:error, reason} -> {:error, "could not read #{path}: #{:file.format_error(reason)}"}
    end
  end
end
