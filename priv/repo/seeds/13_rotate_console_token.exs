import Botanist

alias Console.Deployments.Init

# Cloud only (Init guards on that). It errors, leaving the seed unrecorded to run again, until the
# console-controller service exists.
seed do
  case Init.rotate_console_token() do
    {:error, err} when is_binary(err) -> {:error, err}
    {:error, err} -> {:error, inspect(err)}
    res -> res
  end
end
