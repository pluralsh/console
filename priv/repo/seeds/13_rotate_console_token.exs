import Botanist

alias Console.Deployments.Init

# Cloud only (Init guards on that). It errors, leaving the seed unrecorded to run again, until the
# console-controller service exists.
result =
  seed do
    case Init.rotate_console_token() do
      {:error, err} when is_binary(err) -> {:error, err}
      {:error, err} -> {:error, inspect(err)}
      res -> res
    end
  end

# the seed's transaction has committed by here. Init cleared the token cache already, but a request in
# between could have cached the old token again from the row it could still see.
with {:ok, _} <- result, do: Console.Cache.delete_all()
