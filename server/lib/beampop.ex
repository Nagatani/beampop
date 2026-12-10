defmodule Beampop do
  @moduledoc """
  BeamPop — real-time reaction overlay server for lectures.
  """

  @default_port 4000
  @max_port_attempts 100

  @doc """
  Returns the currently active server port (or the preferred port before startup).
  """
  def port do
    Application.get_env(:beampop, :active_port) || preferred_port()
  end

  @doc """
  Returns the configured preferred starting port (default: 4000).
  """
  def preferred_port do
    case System.get_env("BEAMPOP_PORT") || System.get_env("PORT") do
      nil ->
        Application.get_env(:beampop, :port, @default_port)

      val ->
        case Integer.parse(val) do
          {port, ""} when port > 0 and port < 65_536 -> port
          _ -> @default_port
        end
    end
  end

  @doc """
  Finds the first available TCP port starting from `start_port`, checking both
  `127.0.0.1` and `0.0.0.0` to avoid conflicts with loopback-only listeners.
  """
  def find_available_port(start_port \\ preferred_port(), max_attempts \\ @max_port_attempts) do
    max_port = min(start_port + max_attempts - 1, 65_535)

    Enum.find_value(start_port..max_port, {:error, :no_available_port}, fn candidate ->
      if port_available?(candidate) do
        {:ok, candidate}
      else
        nil
      end
    end)
  end

  defp port_available?(port) do
    with {:ok, loop_sock} <-
           :gen_tcp.listen(port, [:binary, ip: {127, 0, 0, 1}, active: false, reuseaddr: false]),
         :ok <- :gen_tcp.close(loop_sock),
         {:ok, any_sock} <-
           :gen_tcp.listen(port, [:binary, ip: {0, 0, 0, 0}, active: false, reuseaddr: false]),
         :ok <- :gen_tcp.close(any_sock) do
      true
    else
      _ -> false
    end
  end
end
