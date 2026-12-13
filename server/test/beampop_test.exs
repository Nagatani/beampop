defmodule BeampopTest do
  use ExUnit.Case
  import Plug.Test
  import Plug.Conn

  alias Beampop.{IpResolver, RoomServer, Router}

  test "IpResolver returns a valid IPv4 string" do
    ip = IpResolver.lan_ip()
    assert is_binary(ip)
    assert {:ok, _} = :inet.parse_ipv4_address(String.to_charlist(ip))
  end

  test "GET / serves student HTML" do
    conn = conn(:get, "/") |> Router.call([])
    assert conn.status == 200
    assert get_resp_header(conn, "content-type") |> List.first() =~ "text/html"
    assert conn.resp_body =~ "BeamPop"
  end

  test "GET /api/info returns LAN URL and stats JSON" do
    conn = conn(:get, "/api/info") |> Router.call([])
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert is_binary(body["ip"])
    assert is_integer(body["port"])
    assert String.starts_with?(body["url"], "http://")
    assert is_integer(body["student_count"])
  end

  test "GET and POST /api/config updates reactions and text settings" do
    conn = conn(:get, "/api/config") |> Router.call([])
    assert conn.status == 200
    initial = Jason.decode!(conn.resp_body)
    assert is_list(initial["reactions"])

    payload =
      Jason.encode!(%{
        "reactions" => [
          %{"id" => "star", "label" => "すごい", "kind" => "emoji", "value" => "🌟"},
          %{"id" => "text1", "label" => "8888", "kind" => "text", "value" => "8888"}
        ],
        "allow_text" => true,
        "max_text_length" => 30
      })

    post_conn =
      conn(:post, "/api/config", payload)
      |> put_req_header("content-type", "application/json")
      |> Router.call([])

    assert post_conn.status == 200
    updated = Jason.decode!(post_conn.resp_body)
    assert length(updated["reactions"]) == 2
    assert updated["max_text_length"] == 30

    # Restore default config
    {:ok, _} = RoomServer.update_config(RoomServer.default_config())
  end

  test "RoomServer tracks hosts, students, and broadcasts reactions and text" do
    %{student_count: initial_count} = RoomServer.join_host(self())
    assert is_integer(initial_count)

    student = spawn(fn -> Process.sleep(5_000) end)
    %{config: _} = RoomServer.join_student(student)

    assert_receive {:send_json, %{type: "stats", student_count: count}}, 500
    assert count >= 1

    RoomServer.broadcast_reaction("👏")
    assert_receive {:send_json, %{type: "reaction", kind: "emoji", value: "👏"}}, 500

    RoomServer.broadcast_text("わかりやすかったです！")
    assert_receive {:send_json, %{type: "text", text: "わかりやすかったです！"}}, 500

    Process.exit(student, :kill)
    assert_receive {:send_json, %{type: "stats", student_count: after_count}}, 500
    assert after_count == count - 1
  end

  test "RoomServer records reaction and text logs with IP and exports CSV" do
    :ok = RoomServer.clear_logs()

    RoomServer.broadcast_reaction(
      %{"kind" => "emoji", "value" => "🔥", "label" => "熱い"},
      "192.168.10.25"
    )

    RoomServer.broadcast_text("とても分かりやすい説明でした！", "192.168.10.42")

    # Ensure casts are processed before reading logs
    %{logs: logs, log_file: log_file} = RoomServer.get_logs()
    assert length(logs) == 2

    [first, second] = logs
    assert first.type == "reaction"
    assert first.content == "🔥"
    assert first.ip == "192.168.10.25"

    assert second.type == "text"
    assert second.content == "とても分かりやすい説明でした！"
    assert second.ip == "192.168.10.42"

    # Verify auto-written CSV file on disk if initialized
    if is_binary(log_file) do
      assert File.exists?(log_file)
      disk_csv = File.read!(log_file)
      assert disk_csv =~ "192.168.10.25"
      assert disk_csv =~ "とても分かりやすい説明でした！"
    end

    # Verify GET /api/logs and GET /api/logs/csv endpoints
    logs_conn = conn(:get, "/api/logs") |> Router.call([])
    assert logs_conn.status == 200
    logs_json = Jason.decode!(logs_conn.resp_body)
    assert length(logs_json["logs"]) == 2

    csv_conn = conn(:get, "/api/logs/csv") |> Router.call([])
    assert csv_conn.status == 200
    assert get_resp_header(csv_conn, "content-type") |> List.first() =~ "text/csv"
    assert csv_conn.resp_body =~ "timestamp,type,kind,label,content,ip"
    assert csv_conn.resp_body =~ "192.168.10.42"

    del_conn = conn(:delete, "/api/logs") |> Router.call([])
    assert del_conn.status == 200
    assert RoomServer.get_logs().logs == []
  end

  test "find_available_port skips ports that are already in use" do
    {:ok, sock} =
      :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false, reuseaddr: false])

    {:ok, busy_port} = :inet.port(sock)

    try do
      {:ok, fallback_port} = Beampop.find_available_port(busy_port, 20)
      assert fallback_port > busy_port
    after
      :gen_tcp.close(sock)
    end
  end

  describe "host-only endpoint protection" do
    test "rejects LAN clients on host-only endpoints" do
      for {method, path} <- [
            {:get, "/api/info"},
            {:get, "/api/config"},
            {:post, "/api/config"},
            {:get, "/api/logs"},
            {:get, "/api/logs/csv"},
            {:delete, "/api/logs"},
            {:get, "/ws/host"}
          ] do
        conn =
          conn(method, path)
          |> Map.put(:remote_ip, {192, 168, 1, 50})
          |> Router.call([])

        assert conn.status == 403, "expected 403 for #{method} #{path}"
      end
    end

    test "still serves the student page and health check to LAN clients" do
      for path <- ["/", "/api/health"] do
        conn = conn(:get, path) |> Map.put(:remote_ip, {192, 168, 1, 50}) |> Router.call([])
        assert conn.status == 200
      end
    end

    test "rejects foreign browser origins even from loopback" do
      conn =
        conn(:post, "/api/config", "{}")
        |> put_req_header("origin", "https://evil.example.com")
        |> Router.call([])

      assert conn.status == 403
      assert get_resp_header(conn, "access-control-allow-origin") == []
    end

    test "allows the Tauri webview origin and echoes it in CORS headers" do
      conn =
        conn(:get, "/api/config")
        |> put_req_header("origin", "tauri://localhost")
        |> Router.call([])

      assert conn.status == 200
      assert get_resp_header(conn, "access-control-allow-origin") == ["tauri://localhost"]
    end
  end
end
