defmodule Beampop.Router do
  @moduledoc """
  Plug.Router serving the student controller HTML, LAN info API, and WebSocket upgrades.
  """

  use Plug.Router

  plug :cors
  plug :match
  plug :dispatch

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

  get "/ws/host" do
    conn
    |> WebSockAdapter.upgrade(Beampop.WsHandler, [role: :host], timeout: 60_000)
    |> halt()
  end

  get "/ws/student" do
    conn
    |> WebSockAdapter.upgrade(Beampop.WsHandler, [role: :student], timeout: 60_000)
    |> halt()
  end

  options _ do
    send_resp(conn, 204, "")
  end

  match _ do
    send_resp(conn, 404, "Not Found")
  end

  defp send_json(conn, status, data) do
    conn
    |> put_resp_content_type("application/json; charset=utf-8")
    |> put_resp_header("cache-control", "no-store")
    |> send_resp(status, Jason.encode!(data))
  end

  defp cors(conn, _opts) do
    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> put_resp_header("access-control-allow-methods", "GET, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type")
  end
end
