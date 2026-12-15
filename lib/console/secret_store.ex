defmodule Console.SecretStore do
  @moduledoc """
  Optional cloud secret manager integration for the console's core secrets (aes key, jwt, oidc client, erlang cookie,
  admin password, postgres url, ...).

  When opted in (`SECRET_STORE_ENABLED=true`, set by the chart's `secretStore` values), a single managed secret holding
  a flat JSON object keyed by the same names as the console's env vars is fetched from one of the supported
  providers (see `Console.SecretStore.Provider`) at boot, using federated identity (workload identity / IRSA /
  kubernetes auth).  If it cannot be fetched or is not a json object, boot crashes with a clear error rather than
  silently running on placeholder values.

  `get/1` is the lookup `rel/runtime.exs` uses for those secrets: the store wins, then the env var (ie the k8s secret).
  The chart writes `placeholder/0` into the k8s secret when the store is enabled, which is treated as unset.
  """
  alias Console.SecretStore.{AWS, GCP, Azure, Vault}

  @placeholder "__PLRL_SECRET_STORE_PLACEHOLDER__"
  @key {__MODULE__, :secrets}

  @providers %{"aws" => AWS, "gcp" => GCP, "azure" => Azure, "vault" => Vault}

  @doc "The value the chart backfills into the k8s secret when the store is enabled, always treated as unset"
  def placeholder(), do: @placeholder

  def providers(), do: @providers

  @doc """
  Fetches and caches the secret if the store is enabled, crashing if that fails.  Otherwise marks the store disabled,
  so lookups are plain env reads exactly as before the store existed.
  """
  @spec load!(map) :: :ok
  def load!(env \\ System.get_env()), do: :persistent_term.put(@key, secrets!(config(env)))

  defp secrets!({mod, name, opts}), do: fetch!(mod, name, opts)
  defp secrets!(nil), do: nil

  @doc """
  Resolves a secret.  With the store disabled this is exactly `System.get_env/1`.  With it enabled the store wins,
  then the env var, and placeholders and empty strings are nil.
  """
  @spec get(binary) :: binary | nil
  def get(name), do: lookup(:persistent_term.get(@key, nil), name)

  defp lookup(nil, name), do: System.get_env(name)
  defp lookup(%{} = store, name) do
    with nil <- usable(store[name]),
      do: usable(System.get_env(name))
  end

  @doc """
  The value of a secret only if the store provided it, nil when disabled or absent from the store
  """
  @spec stored(binary) :: binary | nil
  def stored(name), do: stored(:persistent_term.get(@key, nil), name)

  defp stored(%{} = store, name), do: usable(store[name])
  defp stored(nil, _), do: nil

  @doc """
  Shares a store provided erlang cookie with in-pod release shells via `persist_cookie/2`, unless remote shells are
  disabled with `SECRET_STORE_REMOTE_SHELL=false` (chart value `secretStore.remoteShell`).  Then no cookie file is
  written, and any stale one is removed, so `bin/console remote`/`rpc`/`eval` from the pod can't connect to the node.
  """
  @spec share_cookie(binary, map) :: :ok | {:error, term}
  def share_cookie(cookie, env \\ System.get_env())
  def share_cookie(_, %{"SECRET_STORE_REMOTE_SHELL" => "false"} = env) do
    File.rm(cookie_file(env))
    :ok
  end
  def share_cookie(cookie, env), do: persist_cookie(cookie, cookie_file(env))

  defp cookie_file(env), do: Map.get(env, "CONSOLE_COOKIE_FILE", "/tmp/.erlang-cookie")

  @doc """
  Writes a store provided erlang cookie to `CONSOLE_COOKIE_FILE` (default `/tmp/.erlang-cookie`, an emptyDir in the
  chart), owner-only, where `rel/env.sh` picks it up as `RELEASE_COOKIE` for `bin/console remote`/`rpc`/`eval`.  It's
  written atomically so a concurrent shell never reads a partial cookie.  Failing to write only warns, since the node
  itself already has the cookie.
  """
  @spec persist_cookie(binary, binary) :: :ok | {:error, term}
  def persist_cookie(cookie, path \\ cookie_file(System.get_env())) do
    tmp = "#{path}.#{System.unique_integer([:positive])}"
    with :ok <- File.write(tmp, cookie),
         :ok <- File.chmod(tmp, 0o600),
         :ok <- File.rename(tmp, path) do
      :ok
    else
      {:error, reason} = err ->
        File.rm(tmp)
        IO.warn("could not persist the secret store erlang cookie to #{path}: #{:file.format_error(reason)}, bin/console remote will need ERLANG_COOKIE")
        err
    end
  end

  @doc """
  Like `get/1` but raises if the secret is not resolvable
  """
  @spec get!(binary) :: binary
  def get!(name) do
    case get(name) do
      nil -> raise ArgumentError, "required secret #{name} is not set in the secret store or the environment"
      val -> val
    end
  end

  @doc """
  Parses the opt-in configuration from env vars.
  """
  @spec config(map) :: {module, binary, map} | nil
  def config(env) do
    case {env["SECRET_STORE_ENABLED"], env["SECRET_STORE_PROVIDER"], env["SECRET_STORE_NAME"]} do
      {"true", provider, name} when is_binary(name) and byte_size(name) > 0 ->
        {provider!(provider), name, options(env)}
      {"true", _, _} ->
        raise ArgumentError, "SECRET_STORE_NAME must be set when the secret store is enabled"
      _ -> nil
    end
  end

  @doc """
  Fetches a provider's raw secret payload and decodes it into a flat string map.
  """
  @spec fetch!(module, binary, map) :: %{binary => binary}
  def fetch!(mod, name, opts) do
    with :ok <- start(mod),
         {:ok, raw} <- mod.fetch(name, opts),
         {:ok, secrets} <- decode(raw) do
      secrets
    else
      {:error, err} -> raise "failed to load secrets from #{inspect(mod)} secret #{name}: #{format(err)}"
    end
  end

  # runtime.exs is evaluated before any app is started, so bring up just what the provider's sdk needs
  defp start(mod) do
    Enum.reduce_while(mod.apps(), :ok, fn app, :ok ->
      case Application.ensure_all_started(app) do
        {:ok, _} -> {:cont, :ok}
        {:error, err} -> {:halt, {:error, "could not start #{app}: #{inspect(err)}"}}
      end
    end)
  end

  @spec decode(binary | map) :: {:ok, %{binary => binary}} | {:error, binary}
  def decode(%{} = map), do: {:ok, stringify(map)}
  def decode(raw) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, %{} = map} -> {:ok, stringify(map)}
      {:ok, _} -> {:error, "secret must be a json object"}
      {:error, _} -> {:error, "secret is not valid json"}
    end
  end

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_binary(v) -> {to_string(k), v}
      {k, nil} -> {to_string(k), nil}
      {k, v} when is_number(v) or is_boolean(v) -> {to_string(k), to_string(v)}
      {k, v} -> {to_string(k), Jason.encode!(v)}
    end)
  end

  defp usable(@placeholder), do: nil
  defp usable(""), do: nil
  defp usable(val), do: val

  for {provider, mod} <- @providers do
    defp provider!(unquote(provider)), do: unquote(mod)
  end
  defp provider!(provider),
    do: raise(ArgumentError, "unknown SECRET_STORE_PROVIDER #{inspect(provider)}, expected one of #{Enum.join(Map.keys(@providers), ", ")}")

  defp options(env) do
    Map.new(
      ~w(region project vault_url address role auth_path namespace),
      & {String.to_atom(&1), env["SECRET_STORE_#{String.upcase(&1)}"]}
    )
  end

  defp format(err) when is_binary(err), do: err
  defp format(err), do: inspect(err)
end
