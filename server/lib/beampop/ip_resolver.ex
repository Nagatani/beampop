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
      {:ok, ifaddrs} -> best_ip(ifaddrs)
      {:error, _} -> "127.0.0.1"
    end
  end

  @doc false
  # Picks the best candidate from `:inet.getifaddrs/0`-shaped data (exposed for tests).
  @spec best_ip([{charlist(), keyword()}]) :: String.t()
  def best_ip(ifaddrs) do
    ifaddrs
    |> Enum.flat_map(&extract_ipv4_candidates/1)
    |> Enum.sort_by(fn {priority, _ip} -> priority end)
    |> case do
      [{_priority, ip} | _] -> format_ip(ip)
      [] -> "127.0.0.1"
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

  # 169.254.0.0/16 (APIPA / link-local) and loopback addresses are never reachable
  # from students' phones.
  defp link_local?({169, 254, _, _}), do: true
  defp link_local?({127, _, _, _}), do: true
  defp link_local?(_), do: false

  # Name fragments of virtual / VPN adapters (VM host-only networks, WSL, Docker,
  # Hyper-V, mesh VPNs). Their addresses are not on the classroom Wi-Fi, so they
  # must lose against any physical adapter, whatever their subnet looks like.
  @virtual_iface_markers ~w(
    vmnet vboxnet virtualbox vmware vethernet hyper-v wsl docker
    tailscale zerotier wireguard loopback
  )
  # Short names that are only meaningful as a prefix (utun0, bridge100, wg0, tap0, ...).
  @virtual_iface_prefixes ~w(utun bridge veth tun tap wg awdl llw)

  # Lower score = higher priority
  defp score_candidate(name, ip) do
    lower = String.downcase(name)

    iface_score =
      cond do
        virtual_iface?(lower) -> 20
        lower == "en0" -> 0
        String.starts_with?(lower, "en") -> 1
        String.starts_with?(lower, ["wlan", "wl", "wi-fi", "wifi", "eth", "ethernet"]) -> 2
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

  defp virtual_iface?(lower_name) do
    String.starts_with?(lower_name, @virtual_iface_prefixes) or
      Enum.any?(@virtual_iface_markers, &String.contains?(lower_name, &1))
  end

  defp format_ip({a, b, c, d}), do: "#{a}.#{b}.#{c}.#{d}"
end
