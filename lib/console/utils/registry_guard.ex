defmodule Console.Utils.RegistryGuard do
  @moduledoc """
  Keeps requests for helm and oci repositories, whose urls are user input, away from hosts they have no business calling.

  It's a `Req` request step, so it also applies to every redirect followed.  Cloud metadata and other link-local
  addresses are always refused.  Hosts within private networks are fine by default, since registries are often in-cluster,
  but once `:private_registries` (`CONSOLE_PRIVATE_REGISTRIES`) is set only the hosts listed there can be.  Loopback always
  has to be listed.

  The connection resolves the host again after this has, so a dns server alternating its answers isn't covered, for which
  a network policy is needed.
  """
  alias Console.Utils.Network

  @spec attach(Req.Request.t) :: Req.Request.t
  def attach(%Req.Request{} = req),
    do: Req.Request.append_request_steps(req, registry_guard: &guard/1)

  defp guard(%Req.Request{url: %URI{host: host}} = req) when is_binary(host) do
    case check(host) do
      :ok -> req
      {:error, err} -> Req.Request.halt(req, %ArgumentError{message: err})
    end
  end
  defp guard(req), do: req

  @doc "Whether a host can be called, one that doesn't resolve is left for the connection to fail on"
  @spec check(binary) :: :ok | {:error, binary}
  def check(host) do
    kinds = Network.resolve(host) |> Enum.map(&Network.classify/1)
    case Enum.all?(kinds, &allowed?(&1, host, private_registries())) do
      true -> :ok
      false -> {:error, "#{host} is not an allowed registry host"}
    end
  end

  defp allowed?(:public, _, _), do: true
  defp allowed?(:reserved, _, _), do: false
  defp allowed?(:private, _, nil), do: true
  defp allowed?(_, _, nil), do: false
  defp allowed?(_, host, hosts), do: Enum.any?(hosts, &matches?(host, &1))

  defp matches?(host, "." <> _ = suffix), do: String.ends_with?(host, suffix)
  defp matches?(host, host), do: true
  defp matches?(_, _), do: false

  defp private_registries() do
    case Console.conf(:private_registries) do
      hosts when is_binary(hosts) and hosts != "" ->
        String.split(hosts, ",", trim: true) |> Enum.map(&String.trim/1)
      _ -> nil
    end
  end
end
