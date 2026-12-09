defmodule ConsoleWeb.FallbackController do
  use ConsoleWeb, :controller

  def call(conn, {:error, "forbidden"}), do: call(conn, {:error, :forbidden})

  def call(conn, {:error, :forbidden}) do
    conn
    |> put_status(403)
    |> json(%{error: "forbidden"})
  end

  def call(conn, {:error, {:bad_request, msg}}) do
    conn
    |> put_status(400)
    |> json(%{error: msg})
  end

  def call(conn, {:error, %Ecto.Changeset{} = cs}) do
    conn
    |> put_status(422)
    |> json(%{error: Console.GraphQl.Helpers.resolve_changeset(cs)})
  end

  def call(conn, {:error, err}) when is_binary(err) or is_atom(err) do
    conn
    |> put_status(401)
    |> json(%{error: err})
  end

  # anything else (e.g. a failed `plural pr template`, whose output says what went wrong) is described the way the
  # GraphQL API describes it, rather than as "unknown error"
  def call(conn, {:error, err}) do
    conn
    |> put_status(400)
    |> json(%{error: describe(err)})
  end

  @ansi ~r/\e\[[0-9;]*[A-Za-z]/

  defp describe(err) do
    case Console.Middleware.ErrorHandler.message(err) do
      msg when is_binary(msg) ->
        case String.trim(Regex.replace(@ansi, msg, "")) do
          "" -> "unknown error"
          msg -> msg
        end
      %{message: msg} when is_binary(msg) -> msg
      other -> to_string(other)
    end
  end
end
