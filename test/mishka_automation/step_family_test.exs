# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamilyTest do
  @moduledoc """
  A step type may name its family (#190): the named and registered family holds it, else the first
  family whose `member?/1` claims it, else it is on "Other steps", never hidden and never on the
  Engine shelf. A family no plugin registers is one warning a boot, a line on its plugin's page and
  a failing test of the test kit.
  """
  # The probes are plugins on global events.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  @moduletag :capture_log

  alias MishkaAutomation.{Plugins, StepFamily}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Test.Hooks.{ProbePeopleDropped, ProbeSeoFamilies, ProbeSeoSteps}
  alias MishkaAutomation.Test.PluginCase
  alias MishkaAutomation.Test.StepFamily.ProbeSeo
  alias MishkaAutomation.Test.StepType.{ProbeMember, ProbeNowhere, ProbeOutline}
  alias MishkaAutomation.Test.StepTypeCase
  alias MishkaAutomationWeb.Builder.Library
  alias MishkaAutomationWeb.Library.Page

  defp key(nil), do: nil
  defp key(family), do: Plugins.key(family)

  defp shelf(library, key),
    do: for(type <- library.types, type.shelf == key, do: type.key)

  defp section(entries, type), do: Enum.find_value(entries, &(&1[:type] == type && &1.section))

  describe "claim/2" do
    test "a named and registered family wins over member?/1, and an extension's claims first" do
      families = Plugins.all(:step_families) ++ [ProbeSeo]

      assert ProbeSeo == StepFamily.claim(ProbeOutline.info(), families)
      assert ProbeSeo == StepFamily.claim(ProbeMember.info(), families)

      assert "logic" ==
               ProbeMember.info() |> StepFamily.claim(Plugins.all(:step_families)) |> key()
    end

    test "a named family that is not registered falls to member?/1, then to none" do
      families = Plugins.all(:step_families)

      assert "people" == ProbeNowhere.info() |> StepFamily.claim(families) |> key()

      without_people = Enum.reject(families, &(Plugins.key(&1) == "people"))
      assert nil == StepFamily.claim(ProbeNowhere.info(), without_people)
      assert "probe.nowhere" == StepFamily.unregistered(ProbeNowhere.info(), families)
      assert nil == StepFamily.unregistered(ProbeOutline.info(), families ++ [ProbeSeo])
    end

    test "a step a group's rules make is never claimed" do
      claims_all =
        for module <- Plugins.all(:step_types),
            module.info().key in ~w(caught recover),
            do: StepFamily.claim(module.info(), Plugins.all(:step_families))

      assert [nil, nil] == claims_all
    end

    test "a missing family is one warning a boot, however often it is read" do
      :persistent_term.erase({StepFamily, :unregistered, "probe.nowhere", "probe.nowhere"})
      families = Plugins.all(:step_families)

      log =
        capture_log(fn ->
          StepFamily.claim(ProbeNowhere.info(), families)
          StepFamily.claim(ProbeNowhere.info(), families)
        end)

      assert [_one] = Regex.scan(~r/names family "probe.nowhere"/, log)
      assert log =~ ~s(on "automation:step_families")
    end
  end

  describe "the pages" do
    setup do
      :ok = plug_in(:step_families, ProbeSeoFamilies)
      :ok = plug_in(:step_types, ProbeSeoSteps, %{extension: :probe})
      :ok
    end

    test "the Library puts the family's steps on its shelf and an unclaimed one on Other steps" do
      :ok = plug_in(:step_families, ProbePeopleDropped)

      library = Page.step_types(nil)

      assert ~w(probe.outline probe.member) -- shelf(library, "probe.seo") == []
      assert "probe.nowhere" in shelf(library, "other")
      assert Enum.sort(shelf(library, "engine")) == ~w(caught recover)

      assert %{label: "Other steps"} = Enum.find(library.shelves, &(&1.key == "other"))
      nowhere = Enum.find(library.types, &(&1.key == "probe.nowhere"))
      assert nowhere.summary =~ "probe.nowhere"
    end

    test "the builder offers an unclaimed step under Other steps, never a made one" do
      :ok = plug_in(:step_families, ProbePeopleDropped)

      entries = Library.steps(%{})

      assert "probe.seo" == section(entries, "probe.outline")
      assert "other" == section(entries, "probe.nowhere")
      refute section(entries, "caught")
      assert entries |> Enum.map(& &1.section) |> List.last() == "other"
    end

    test "the plugin's page says which of its steps needs a family", ctx do
      %{site: site} = automation_site(ctx)

      assert %{needs_family: [line]} = Installed.fetch("probe", site.id)
      assert line =~ "probe.nowhere"
    end

    test "the test kit holds a family's steps and fails a step naming a missing family" do
      PluginCase.check_steps!(ProbeSeo, [ProbeOutline, ProbeMember])
      StepTypeCase.check_family!(ProbeOutline)

      error =
        assert_raise ExUnit.AssertionError, fn -> StepTypeCase.check_family!(ProbeNowhere) end

      assert error.message =~ ~s(names family "probe.nowhere")

      assert_raise ExUnit.AssertionError, fn ->
        PluginCase.check_steps!(ProbeSeo, [ProbeNowhere])
      end
    end
  end
end
