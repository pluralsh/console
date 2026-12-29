defmodule ConsoleWeb.Plugs.RemoteIp do
  @moduledoc """
  Resolves the client's ip from `x-forwarded-for`, which anyone can send, so only the entries our own proxies appended
  can be believed.

  Proxies are assumed to be within the network by default: the header is ignored when the connection itself comes from a
  public address, and otherwise the client is the last public address in it.  A proxy with a public address, like a cdn or
  google's load balancers, would be taken for the client, and needs `:proxy_hops` (`CONSOLE_PROXY_HOPS`, or
  `console.config.proxyHops` in the helm chart) set to the number of entries our proxies append to the header, 0 being none.
  """
  alias RemoteIp.Headers
  alias Console.Utils.Network

  @header "x-forwarded-for"

  def init(opts), do: opts

  def call(%{req_headers: headers} = conn, _) do
    ips = Headers.take(headers, [@header])
          |> Headers.parse(%{})
          |> Enum.reverse()
    %{conn | remote_ip: find_ip(ips, conn.remote_ip, Console.conf(:proxy_hops))}
  end

  defp find_ip([], peer, _), do: peer
  defp find_ip(_, peer, 0), do: peer
  defp find_ip(ips, _, hops) when is_integer(hops), do: Enum.at(ips, hops - 1) || List.last(ips)
  defp find_ip(ips, peer, _) do
    case Network.internal?(peer) do
      true -> Enum.find(ips, &!Network.internal?(&1)) || internal_ip(ips)
      false -> peer
    end
  end

  # everything is within the network, so the client can't be told apart from the proxies.  Assume a load balancer in front
  # of an ingress controller
  defp internal_ip([_, ip | _]), do: ip
  defp internal_ip([ip]), do: ip
end
