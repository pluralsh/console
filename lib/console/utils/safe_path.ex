defmodule Console.Utils.SafePath do
  @moduledoc """
  Resolves user-provided paths that have to stay within a directory, eg a git checkout.
  """
  @type error :: {:error, binary}

  @doc """
  Joins a path to a directory, failing if it'd leave it through `..` or a symlink.  A leading `/` means the directory itself.
  """
  @spec join(binary, binary) :: {:ok, binary} | error
  def join(dir, path) do
    with {:ok, relative} <- normalize(path),
         {:ok, _} <- Path.safe_relative(relative, dir) do
      {:ok, Path.join(dir, relative)}
    else
      _ -> {:error, "path #{path} is outside of the repository"}
    end
  end

  @doc "Collapses the `.` and `..` segments of a path, failing if it climbs above where it started"
  @spec normalize(binary) :: {:ok, binary} | :error
  def normalize(path) do
    Path.split(path)
    |> Enum.reduce_while([], &segment/2)
    |> case do
      :error -> :error
      [] -> {:ok, "."}
      segments -> {:ok, Enum.reverse(segments) |> Path.join()}
    end
  end

  defp segment(seg, acc) when seg in ["/", "."], do: {:cont, acc}
  defp segment("..", []), do: {:halt, :error}
  defp segment("..", [_ | rest]), do: {:cont, rest}
  defp segment(seg, acc), do: {:cont, [seg | acc]}
end
