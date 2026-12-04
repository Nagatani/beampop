defmodule Beampop do
  @moduledoc """
  BeamPop — real-time reaction overlay server for lectures.
  """

  def port do
    case System.get_env("BEAMPOP_PORT") || System.get_env("PORT") do
      nil ->
        Application.get_env(:beampop, :port, 4000)

      val ->
        case Integer.parse(val) do
          {port, ""} when port > 0 and port < 65_536 -> port
          _ -> 4000
        end
    end
  end
end
