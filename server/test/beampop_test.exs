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

  test "RoomServer tracks hosts, students, and broadcasts reactions" do
    %{student_count: initial_count} = RoomServer.join_host(self())
    assert is_integer(initial_count)

    student = spawn(fn -> Process.sleep(5_000) end)
    :ok = RoomServer.join_student(student)

    assert_receive {:send_json, %{type: "stats", student_count: count}}, 500
    assert count >= 1

    RoomServer.broadcast_reaction("👏")
    assert_receive {:send_json, %{type: "reaction", emoji: "👏"}}, 500

    Process.exit(student, :kill)
    assert_receive {:send_json, %{type: "stats", student_count: after_count}}, 500
    assert after_count == count - 1
  end
end
