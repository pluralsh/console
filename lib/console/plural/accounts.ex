defmodule Console.Plural.Accounts do
  use Console.Plural.Base
  require Logger
  alias Console.Plural.{Account, OIDCProvider}

  defmodule Query, do: defstruct [:account, :helpQuestion]

  defmodule Mutation, do: defstruct [:createOidcProvider, :updateOidcProvider, :deleteOidcProvider]

  @doc """
  Fetches this console's Plural account, which licensing is derived from.  If the Plural api rejects the full query
  (eg it hasn't deployed a field we've since started asking for), falls back to a query of only long-standing fields
  so a schema mismatch can never lock a console out of its licensed features.
  """
  def account() do
    case fetch_account(account_query()) do
      {:error, [_ | _] = errors} ->
        Logger.warning "Plural account query failed (#{Enum.join(errors, "; ")}), falling back to core account query"
        fetch_account(account_core_query())
      res -> res
    end
  end

  defp fetch_account(query) do
    query
    |> Client.run(%{}, %Query{account: Account.spec()})
    |> when_ok(fn %Query{account: result} -> result end)
  end

  def ai(prompt) do
    ai_query()
    |> Client.run(%{prompt: prompt}, %Query{})
    |> when_ok(& &1.helpQuestion)
  end

  def create_oidc_provider(attrs) do
    create_oidc_provider()
    |> Client.run(%{attributes: attrs}, %Mutation{createOidcProvider: OIDCProvider.spec()})
    |> when_ok(& &1.createOidcProvider)
  end

  def update_oidc_provider(id, attrs) do
    update_oidc_provider()
    |> Client.run(%{id: id, attributes: attrs}, %Mutation{updateOidcProvider: OIDCProvider.spec()})
    |> when_ok(& &1.updateOidcProvider)
  end

  def delete_oidc_provider(id) do
    delete_oidc_provider()
    |> Client.run(%{id: id}, %Mutation{deleteOidcProvider: OIDCProvider.spec()})
    |> when_ok(& &1.deleteOidcProvider)
  end
end
