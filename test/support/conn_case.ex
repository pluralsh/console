defmodule ConsoleWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  it cannot be async. For this reason, every test runs
  inside a transaction which is reset at the beginning
  of the test unless the test case is marked as async.
  """

  use ExUnit.CaseTemplate
  import Plug.Conn
  alias Console.Schema.{User, Cluster, AccessToken, BootstrapToken}

  using do
    quote do
      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      alias ConsoleWeb.Router.Helpers, as: Routes
      import Console.Factory
      import Console.TestHelpers
      import ConsoleWeb.ConnCase

      # The default endpoint for testing
      @endpoint ConsoleWeb.Endpoint

      def json_post(conn, path, body) do
        conn
        |> put_req_header("content-type", "application/json")
        |> post(path, JSON.encode!(body))
      end

      def json_put(conn, path, body) do
        conn
        |> put_req_header("content-type", "application/json")
        |> put(path, JSON.encode!(body))
      end
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Console.Repo, shared: not tags[:async])
    test = self()

    on_exit(fn ->
      Console.TestHelpers.drain_background_tasks(test)
      Ecto.Adapters.SQL.Sandbox.stop_owner(pid)
    end)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  def add_auth_headers(conn, %User{} = user) do
    {:ok, token, _} = Console.Guardian.encode_and_sign(user)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end
  def add_auth_headers(conn, %Cluster{deploy_token: token}),
    do: put_req_header(conn, "authorization", "Token #{token}")
  def add_auth_headers(conn, %AccessToken{token: token}),
    do: put_req_header(conn, "authorization", "Token #{token}")
  def add_auth_headers(conn, %BootstrapToken{token: token}),
    do: put_req_header(conn, "authorization", "Token #{token}")

  def valid_response(conn, status) do
    Oaskit.Test.valid_response(Console.OpenAPI, conn, status)
  end
end
