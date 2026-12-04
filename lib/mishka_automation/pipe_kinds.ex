# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKinds.Always do
  @moduledoc "The core pipe kind `always` (the default): a run always takes it."
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "always"
  @impl true
  def label, do: gettext("Always")
  @impl true
  def summary, do: gettext("A run always takes it.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "plain"
  @impl true
  def icon, do: "arrow-right"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end

defmodule MishkaAutomation.PipeKinds.Condition do
  @moduledoc "The core pipe kind `condition`: a run takes it when its condition holds."
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "condition"
  @impl true
  def label, do: gettext("Condition")
  @impl true
  def summary, do: gettext("A run takes it when its condition holds.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "ok"
  @impl true
  def icon, do: "diamond"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end

defmodule MishkaAutomation.PipeKinds.Success do
  @moduledoc """
  The core pipe kind `success`: a run takes it when its group's last step ends with one of its
  good outcomes (any outcome that is not one of its step type's failures).
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "success"
  @impl true
  def label, do: gettext("Success path")
  @impl true
  def summary, do: gettext("A run takes it when the step before it went well.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "ok"
  @impl true
  def icon, do: "check"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and good(ctx) != []
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil

  defp good(ctx), do: Map.get(ctx, :outcomes, []) -- Map.get(ctx, :failures, ["error"])
end

defmodule MishkaAutomation.PipeKinds.Failure do
  @moduledoc """
  The core pipe kind `failure`: a run takes it when its group's last step fails (`error`) or ends
  with one of its step type's failures (`rejected`, `timed_out`).
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "failure"
  @impl true
  def label, do: gettext("Failure path")
  @impl true
  def summary, do: gettext("A run takes it when the step before it did not go well.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "no"
  @impl true
  def icon, do: "close"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and Map.get(ctx, :outcomes, []) != []
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end

defmodule MishkaAutomation.PipeKinds.Loop do
  @moduledoc """
  The core pipe kind `loop`: a pipe back to a group a run already passed, taken at most
  `max_visits` times; when its rounds are used up the run takes the next pipe or fails (`at_cap`).
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "loop"
  @impl true
  def label, do: gettext("Loop")
  @impl true
  def summary, do: gettext("A run goes back, at most a few rounds.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "loop"
  @impl true
  def icon, do: "refresh"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end
