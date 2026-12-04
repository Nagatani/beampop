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
end
