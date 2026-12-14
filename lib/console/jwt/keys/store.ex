defmodule Console.JWT.Keys.Store do
  @moduledoc """
  Where `Console.JWT.Keys` reads its keys from, kept apart so what it does when the database can't be read is testable.
  """
  import Ecto.Query, only: [from: 2]
  alias Console.Repo
  alias Console.JWT.Keys
  alias Console.Schema.JwtSigningKey

  @doc "The keys the JWKS serves"
  @spec published() :: [JwtSigningKey.t]
  def published(), do: JwtSigningKey.published() |> JwtSigningKey.ordered() |> Repo.all()

  @doc "The keys the JWKS serves, making the first key if there is none to sign with"
  @spec published_with_active() :: [JwtSigningKey.t]
  def published_with_active() do
    keys = published()

    case Enum.any?(keys, & &1.state == :active) do
      true -> keys
      false ->
        {:ok, _} = ensure_active()
        published()
    end
  end

  # the first key, made once however many nodes boot together
  defp ensure_active() do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [Keys.lock()])

      case Repo.one(from(k in JwtSigningKey, where: k.state == ^:active, limit: 1)) do
        %JwtSigningKey{} = key -> key
        nil ->
          case Keys.create(:active) do
            {:ok, key} -> key
            {:error, err} -> Repo.rollback(err)
          end
      end
    end)
  end
end
