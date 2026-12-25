defmodule ConsoleWeb.Plugs.LoadResource do
  @moduledoc """
  `Guardian.Plug.LoadResource`, except a resource an earlier plug already authenticated is kept.

  `ConsoleWeb.Plugs.Token` (and `ConsoleWeb.Plugs.DevboxToken`) put the user they authenticate as the current resource,
  alongside synthetic `%{"sub" => "user:<id>"}` claims.  Guardian's plug would always rebuild the user from those
  claims, which drops what the token carried, most importantly an access token's scopes, so a scoped token would act
  like an unscoped one.
  """
  @behaviour Plug
  alias Guardian.Plug.LoadResource

  @impl Plug
  def init(opts), do: LoadResource.init(opts)

  @impl Plug
  def call(conn, opts) do
    case Guardian.Plug.current_resource(conn, opts) do
      nil -> LoadResource.call(conn, opts)
      _ -> conn
    end
  end
end
