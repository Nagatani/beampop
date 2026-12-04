defmodule Beampop.IpResolver do
  @moduledoc """
  Resolves the host machine's local LAN IPv4 address for student access.
  """

  @doc """
  Returns the best candidate LAN IPv4 address as a string (e.g. "192.168.1.42").
  Falls back to "127.0.0.1" if no LAN interface is available.
  """
  @spec lan_ip() :: String.t()
  def lan_ip do
    case :inet.getifaddrs() do
      {:ok, ifaddrs} ->
        ifaddrs
        |> Enum.flat_map(&extract_ipv4_candidates/1)
        |> Enum.sort_by(fn {priority, _ip} -> priority end)
        |> case do
          [{_priority, ip} | _] -> format_ip(ip)
          [] -> "127.0.0.1"
        end

      {:error, _} ->
        "127.0.0.1"
    end
  end

  defp extract_ipv4_candidates({ifname, opts}) do
    flags = Keyword.get(opts, :flags, [])
    name = List.to_string(ifname)

    if :up in flags and :running in flags and :loopback not in flags do
      opts
      |> Keyword.get_values(:addr)
      |> Enum.filter(&ipv4?/1)
      |> Enum.reject(&link_local?/1)
      |> Enum.map(fn ip -> {score_candidate(name, ip), ip} end)
    else
      []
    end
  end

  defp ipv4?({a, b, c, d})
       when a in 0..255 and b in 0..255 and c in 0..255 and d in 0..255,
       do: true

  defp ipv4?(_), do: false

  # 169.254.0.0/16 (APIPA / link-local)
  defp link_local?({169, 254, _, _}), do: true
  defp link_local?({127, _, _, _}), do: true
  defp link_local?(_), do: false

  # Lower score = higher priority
  defp score_candidate(name, ip) do
    iface_score =
      cond do
        name == "en0" -> 0
        String.starts_with?(name, "en") -> 1
        String.starts_with?(name, "wlan") or String.starts_with?(name, "eth") -> 2
        String.starts_with?(name, "utun") or String.starts_with?(name, "bridge") -> 20
        true -> 10
      end

    subnet_score =
      case ip do
        {192, 168, _, _} -> 0
        {10, _, _, _} -> 1
        {172, b, _, _} when b in 16..31 -> 2
        _ -> 5
      end

    {iface_score, subnet_score}
  end

  defp format_ip({a, b, c, d}), do: "#{a}.#{b}.#{c}.#{d}"
end
