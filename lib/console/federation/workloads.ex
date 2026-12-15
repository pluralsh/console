defmodule Console.Federation.Workloads do
  @moduledoc """
  The identities a deployment operator gives each kind of workload by default, as it reports them on its exchange:
  `%{kind => %{"namespace" => ns, "service_account" => sa, "pod_prefix" => prefix}}`, every field optional.  The operator
  owns those choices, so the console verifies workloads against what it reported rather than a copy of its own, see
  `Console.Federation.Identity`.

  They're reported by the authenticated operator, which can already act as the whole cluster, so the only checks are
  that they're well formed Kubernetes names for a known kind.
  """
  alias Console.Federation.Identity

  # a dns-1123 label, which namespaces are, and service account and deployment names are within
  @label ~r/^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$/
  @subdomain ~r/^[a-z0-9]([-a-z0-9.]{0,251}[a-z0-9])?$/

  @spec sanitize(term) :: {:ok, map} | {:error, binary}
  def sanitize(nil), do: {:ok, nil}
  def sanitize(%{} = workloads) do
    Enum.reduce_while(workloads, {:ok, %{}}, fn {kind, identity}, {:ok, acc} ->
      case sanitize_one(kind, identity) do
        {:ok, identity} -> {:cont, {:ok, Map.put(acc, kind, identity)}}
        err -> {:halt, err}
      end
    end)
  end
  def sanitize(_), do: {:error, "workloads must be a map of workload kinds to identities"}

  defp sanitize_one(kind, %{} = identity) do
    with true <- kind in Identity.kinds() || {:error, "unknown workload kind #{inspect(kind)}"},
         {:ok, ns} <- field(identity, "namespace", @label),
         {:ok, sa} <- field(identity, "service_account", @subdomain),
         {:ok, prefix} <- prefix(kind, identity["pod_prefix"]) do
      {:ok, %{"namespace" => ns, "service_account" => sa, "pod_prefix" => prefix} |> Map.reject(fn {_, v} -> is_nil(v) end)}
    end
  end
  defp sanitize_one(kind, _), do: {:error, "the identity of #{inspect(kind)} must be a map"}

  defp field(identity, name, re) do
    case identity[name] do
      nil -> {:ok, nil}
      "" -> {:ok, nil}
      value when is_binary(value) -> if Regex.match?(re, value), do: {:ok, value}, else: {:error, "invalid #{name} #{inspect(value)}"}
      _ -> {:error, "#{name} must be a string"}
    end
  end

  # only the gateway's pods are named by the operator alone, everyone else's carry their run's id.  The prefix is a
  # deployment name and the dash replicasets append, so one prefix can't swallow another deployment's pods.
  defp prefix(_, nil), do: {:ok, nil}
  defp prefix("devbox-gateway", prefix) when is_binary(prefix) do
    with true <- String.ends_with?(prefix, "-") || {:error, "pod_prefix must end with -"},
         true <- Regex.match?(@label, String.trim_trailing(prefix, "-")) || {:error, "invalid pod_prefix #{inspect(prefix)}"},
      do: {:ok, prefix}
  end
  defp prefix(kind, _), do: {:error, "only the devbox gateway's pod prefix is reported, not #{kind}'s"}
end
