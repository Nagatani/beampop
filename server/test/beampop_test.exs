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

    RoomServer.broadcast_reaction(%{"kind" => "emoji", "value" => "👏"})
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

  describe "WsHandler" do
    alias Beampop.WsHandler

    setup do
      {:ok, _} = RoomServer.update_config(RoomServer.default_config())
      RoomServer.join_host(self())
      # Rate-limit buckets are per IP and shared across tests, so use a fresh IP each time.
      ip = unique_ip()
      {:push, _frames, state} = WsHandler.init(role: :student, remote_ip: ip)
      %{student: state, ip: ip}
    end

    defp unique_ip do
      n = System.unique_integer([:positive])
      "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
    end

    defp send_student(state, msg),
      do: WsHandler.handle_in({Jason.encode!(msg), [opcode: :text]}, state)

    defp drain_reactions(acc \\ 0) do
      receive do
        {:send_json, %{type: "reaction"}} -> drain_reactions(acc + 1)
      after
        100 -> acc
      end
    end

    test "broadcasts configured reactions by id and ignores unknown ids", %{
      student: state,
      ip: ip
    } do
      {:ok, state} = send_student(state, %{type: "reaction", id: "clap"})
      assert_receive {:send_json, %{type: "reaction", value: "👏", ip: ^ip}}, 500

      {:ok, _} = send_student(state, %{type: "reaction", id: "nope"})
      refute_receive {:send_json, %{type: "reaction"}}, 100
    end

    test "ignores free-form emoji that is not in the configuration", %{student: state} do
      {:ok, _} = send_student(state, %{type: "reaction", emoji: "💩"})
      refute_receive {:send_json, %{type: "reaction"}}, 100
    end

    test "rate limits a flooding student", %{student: state} do
      Enum.reduce(1..30, state, fn _, acc ->
        {:ok, acc} = send_student(acc, %{type: "reaction", id: "clap"})
        acc
      end)

      count = drain_reactions()
      assert count >= 10 and count <= 12
    end

    test "shares the rate limit across connections from the same IP", %{student: a, ip: ip} do
      {:push, _, b} = WsHandler.init(role: :student, remote_ip: ip)

      Enum.each(1..15, fn i ->
        {:ok, _} =
          send_student(if(rem(i, 2) == 0, do: a, else: b), %{type: "reaction", id: "clap"})
      end)

      count = drain_reactions()
      assert count >= 10 and count <= 12
    end

    test "rate limits each IP independently", %{student: a} do
      {:push, _, other} = WsHandler.init(role: :student, remote_ip: unique_ip())

      Enum.each(1..15, fn _ -> {:ok, _} = send_student(a, %{type: "reaction", id: "clap"}) end)
      assert drain_reactions() <= 12

      {:ok, _} = send_student(other, %{type: "reaction", id: "clap"})
      assert_receive {:send_json, %{type: "reaction"}}, 500
    end

    test "picks up config broadcasts so new reactions become usable", %{student: state} do
      config = %{
        "reactions" => [%{"id" => "star", "label" => "すごい", "kind" => "emoji", "value" => "🌟"}]
      }

      {:ok, updated} = RoomServer.update_config(config)

      {:push, _, state} =
        WsHandler.handle_info({:send_json, %{type: "config", config: updated}}, state)

      {:ok, _} = send_student(state, %{type: "reaction", id: "star"})
      assert_receive {:send_json, %{type: "reaction", value: "🌟"}}, 500

      {:ok, _} = RoomServer.update_config(RoomServer.default_config())
    end

    test "host connections cannot inject reactions" do
      {:push, _, host} = WsHandler.init(role: :host, remote_ip: "127.0.0.1")

      {:ok, _} =
        WsHandler.handle_in(
          {Jason.encode!(%{type: "reaction", kind: "image", value: "data:image/png;base64,AAAA"}),
           [opcode: :text]},
          host
        )

      refute_receive {:send_json, %{type: "reaction"}}, 100
    end
  end

  describe "session log retention" do
    test "keeps the newest 2,000 entries, oldest first, in memory, CSV and on disk" do
      :ok = RoomServer.clear_logs()

      for i <- 1..2_250, do: RoomServer.broadcast_text("msg #{i}", "10.9.9.9")

      %{logs: logs, log_file: log_file} = RoomServer.get_logs()
      assert length(logs) == 2_000
      assert hd(logs).content == "msg 251"
      assert List.last(logs).content == "msg 2250"

      {_name, csv} = RoomServer.export_logs_csv()
      rows = csv |> String.split("\r\n", trim: true) |> tl()
      assert length(rows) == 2_000
      assert hd(rows) =~ "msg 251"

      # The auto-saved file is append-only and keeps everything.
      disk = File.read!(log_file)
      assert disk =~ "msg 1,"
      assert disk =~ "msg 2250,"

      :ok = RoomServer.clear_logs()
    end
  end

  describe "IpResolver.best_ip/1" do
    defp iface(name, addrs) do
      {String.to_charlist(name), [flags: [:up, :running]] ++ Enum.map(addrs, &{:addr, &1})}
    end

    test "prefers the physical Wi-Fi adapter over virtual adapters" do
      ifaddrs = [
        iface("vEthernet (WSL)", [{172, 20, 112, 1}]),
        iface("VirtualBox Host-Only Network", [{192, 168, 56, 1}]),
        iface("Wi-Fi", [{10, 0, 5, 23}]),
        iface("utun3", [{192, 168, 200, 2}])
      ]

      assert IpResolver.best_ip(ifaddrs) == "10.0.5.23"
    end

    test "prefers en0 on macOS and skips link-local addresses" do
      ifaddrs = [
        iface("bridge100", [{192, 168, 64, 1}]),
        iface("en0", [{169, 254, 3, 4}, {192, 168, 86, 44}]),
        iface("en5", [{192, 168, 1, 9}])
      ]

      assert IpResolver.best_ip(ifaddrs) == "192.168.86.44"
    end

    test "falls back to a virtual adapter, then to loopback" do
      assert IpResolver.best_ip([iface("vmnet8", [{172, 16, 1, 1}])]) == "172.16.1.1"
      assert IpResolver.best_ip([]) == "127.0.0.1"
    end
  end

  describe "CSV export" do
    test "neutralises spreadsheet formulas in student-controlled fields" do
      for payload <- ["=HYPERLINK(\"http://x\")", "+1+1", "-2+3", "@SUM(A1)", "\tcmd"] do
        assert String.starts_with?(RoomServer.csv_escape(payload), ["'", "\"'"]),
               "not neutralised: #{inspect(payload)}"
      end

      assert RoomServer.csv_escape("=1,2") == "\"'=1,2\""
      assert RoomServer.csv_escape("わかりました") == "わかりました"
      assert RoomServer.csv_escape("say \"hi\"") == "\"say \"\"hi\"\"\""
      assert RoomServer.csv_escape(nil) == ""
    end

    test "exported CSV does not contain a raw leading formula" do
      :ok = RoomServer.clear_logs()
      RoomServer.broadcast_text("=HYPERLINK(\"http://evil\",\"click\")", "192.168.1.7")
      {_name, csv} = RoomServer.export_logs_csv()
      [_header, row | _] = String.split(csv, "\r\n")
      assert row =~ ",\"'=HYPERLINK("
    end
  end

  describe "config size limits" do
    test "a config with the maximum number of maximum-size images is accepted" do
      # "data:image/png;base64," + padding up to exactly the per-image limit
      image = "data:image/png;base64," <> String.duplicate("A", 150_000 - 22)

      reactions =
        for i <- 1..12,
            do: %{"id" => "img#{i}", "label" => "スタンプ#{i}", "kind" => "image", "value" => image}

      body = Jason.encode!(%{"reactions" => reactions, "allow_text" => true})
      assert byte_size(body) <= RoomServer.max_config_body_bytes()

      conn =
        conn(:post, "/api/config", body)
        |> put_req_header("content-type", "application/json")
        |> Router.call([])

      assert conn.status == 200
      assert length(Jason.decode!(conn.resp_body)["reactions"]) == 12
    after
      {:ok, _} = RoomServer.update_config(RoomServer.default_config())
    end

    test "an image over the per-image limit is dropped" do
      too_big = "data:image/png;base64," <> String.duplicate("A", 150_001)

      assert {:error, _} =
               RoomServer.update_config(%{
                 "reactions" => [%{"id" => "big", "kind" => "image", "value" => too_big}]
               })
    end
  end
end
