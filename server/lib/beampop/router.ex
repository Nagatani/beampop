defmodule Beampop.Router do
  @moduledoc """
  Plug.Router serving the student controller HTML, LAN info & config API, and WebSocket upgrades.
  """

  use Plug.Router
  import Bitwise, only: [>>>: 2]

  @max_config_body_bytes 2_000_000

  # WebSocket frame limits (Bandit/WebSockAdapter default to 8-10 MB). Students only
  # send short JSON messages and the overlay only sends pings, so anything larger is
  # rejected (close code 1009) before it is buffered and JSON-decoded.
  @student_max_frame_bytes 16_384
  @host_max_frame_bytes 65_536

  # Endpoints that only the instructor's desktop overlay (same machine) may use.
  # Students on the LAN only need `/`, `/api/health` and `/ws/student`.
  @host_only_paths ["/api/info", "/api/config", "/api/logs", "/api/logs/csv", "/ws/host"]

  # Origins of the Tauri webview (macOS/Linux: tauri://localhost, Windows: http://tauri.localhost).
  @tauri_origins ["tauri://localhost", "http://tauri.localhost", "https://tauri.localhost"]

  plug(:cors)
  plug(:restrict_host_only)
  plug(:match)
  plug(:dispatch)

  get "/" do
    html_path = Path.join(:code.priv_dir(:beampop), "static/student.html")

    conn
    |> put_resp_content_type("text/html; charset=utf-8")
    |> put_resp_header("cache-control", "no-store")
    |> send_file(200, html_path)
  end

  get "/api/health" do
    send_json(conn, 200, %{status: "ok"})
  end

  get "/api/info" do
    ip = Beampop.IpResolver.lan_ip()
    port = Beampop.port()
    stats = Beampop.RoomServer.get_stats()

    send_json(conn, 200, %{
      ip: ip,
      port: port,
      url: "http://#{ip}:#{port}",
      ws_host_url: "ws://127.0.0.1:#{port}/ws/host",
      student_count: stats.student_count,
      host_count: stats.host_count
    })
  end

  get "/api/config" do
    send_json(conn, 200, Beampop.RoomServer.get_config())
  end

  post "/api/config" do
    case read_full_body(conn, @max_config_body_bytes) do
      {:ok, body, conn} ->
        case Jason.decode(body) do
          {:ok, payload} when is_map(payload) ->
            case Beampop.RoomServer.update_config(payload) do
              {:ok, updated} ->
                send_json(conn, 200, updated)

              {:error, reason} ->
                send_json(conn, 400, %{error: reason})
            end

          _ ->
            send_json(conn, 400, %{error: "invalid JSON payload"})
        end

      {:error, :too_large, conn} ->
        send_json(conn, 413, %{error: "config payload too large"})

      {:error, _reason, conn} ->
        send_json(conn, 400, %{error: "failed to read request body"})
    end
  end

  get "/api/logs" do
    send_json(conn, 200, Beampop.RoomServer.get_logs())
  end

  get "/api/logs/csv" do
    {filename, csv} = Beampop.RoomServer.export_logs_csv()

    conn
    |> put_resp_content_type("text/csv; charset=utf-8")
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("content-disposition", "attachment; filename=\"#{filename}\"")
    |> send_resp(200, csv)
  end

  delete "/api/logs" do
    Beampop.RoomServer.clear_logs()
    send_json(conn, 200, %{status: "ok"})
  end

  get "/ws/host" do
    remote_ip = format_remote_ip(conn)

    conn
    |> WebSockAdapter.upgrade(Beampop.WsHandler, [role: :host, remote_ip: remote_ip],
      timeout: 60_000,
      max_frame_size: @host_max_frame_bytes
    )
    |> halt()
  end

  get "/ws/student" do
    remote_ip = format_remote_ip(conn)

    conn
    |> WebSockAdapter.upgrade(Beampop.WsHandler, [role: :student, remote_ip: remote_ip],
      timeout: 60_000,
      max_frame_size: @student_max_frame_bytes
    )
    |> halt()
  end

  options _ do
    send_resp(conn, 204, "")
  end

  match _ do
    send_resp(conn, 404, "Not Found")
  end

  defp read_full_body(conn, limit, acc \\ "") do
    case Plug.Conn.read_body(conn, length: limit) do
      {:ok, chunk, conn} ->
        body = acc <> chunk
        if byte_size(body) > limit, do: {:error, :too_large, conn}, else: {:ok, body, conn}

      {:more, chunk, conn} ->
        body = acc <> chunk

        if byte_size(body) > limit,
          do: {:error, :too_large, conn},
          else: read_full_body(conn, limit, body)

      {:error, reason} ->
        {:error, reason, conn}
    end
  end

  defp send_json(conn, status, data) do
    conn
    |> put_resp_content_type("application/json; charset=utf-8")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, Jason.encode!(data))
  end

  # BeamPop is accessed directly (no reverse proxy), so `X-Forwarded-For` is never
  # trusted: it would let clients spoof the IP recorded in session logs.
  defp format_remote_ip(conn) do
    case conn.remote_ip do
      tuple when is_tuple(tuple) -> tuple |> :inet.ntoa() |> to_string()
      _ -> "unknown"
    end
  end

  defp cors(conn, _opts) do
    case request_origin(conn) do
      origin when is_binary(origin) ->
        if allowed_host_origin?(origin) do
          conn
          |> put_resp_header("access-control-allow-origin", origin)
          |> put_resp_header("vary", "origin")
          |> put_resp_header("access-control-allow-methods", "GET, POST, DELETE, OPTIONS")
          |> put_resp_header("access-control-allow-headers", "content-type")
        else
          conn
        end

      nil ->
        conn
    end
  end

  defp restrict_host_only(%Plug.Conn{request_path: path} = conn, _opts)
       when path in @host_only_paths do
    origin = request_origin(conn)

    if loopback?(conn.remote_ip) and (is_nil(origin) or allowed_host_origin?(origin)) do
      conn
    else
      conn
      |> send_json(403, %{error: "forbidden"})
      |> halt()
    end
  end

  defp restrict_host_only(conn, _opts), do: conn

  defp request_origin(conn) do
    case get_req_header(conn, "origin") do
      [origin | _] when origin != "" -> origin
      _ -> nil
    end
  end

  @doc false
  def allowed_host_origin?(origin) when origin in @tauri_origins, do: true

  def allowed_host_origin?(origin) when is_binary(origin) do
    # Allow local development previews (e.g. http://localhost:1420, http://127.0.0.1:4000).
    case URI.parse(origin) do
      %URI{scheme: scheme, host: host} when scheme in ["http", "https"] ->
        host in ["localhost", "127.0.0.1", "[::1]", "::1"]

      _ ->
        false
    end
  end

  def allowed_host_origin?(_), do: false

  defp loopback?({127, _, _, _}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0, 0, 1}), do: true
  defp loopback?({0, 0, 0, 0, 0, 0xFFFF, a, _b}), do: a >>> 8 == 127
  defp loopback?(_), do: false
end
