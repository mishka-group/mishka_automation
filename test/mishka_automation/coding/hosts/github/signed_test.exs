# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.SignedTest do
  @moduledoc """
  The connections the steps that ask GitHub, and the templates made of them, offer: those of the kind
  `github` alone, and a held name none of them has says so.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.CodeShelf, only: [connection!: 1]

  alias MishkaAutomation.Builder.Typed
  alias MishkaAutomation.Coding.Hosts.GitHub.PullNews
  alias MishkaAutomation.Coding.Template.PrBabysitter
  alias MishkaAutomation.StepType.Http

  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    MishkaAutomation.create_connection!(
      %{
        name: "GitHub · a token",
        kind: "bearer",
        secret: "a-plain-token-of-the-test",
        base_url: "https://api.github.com"
      },
      opts
    )

    connection!(opts)
    %{people: [ctx.admin, create_user_with_permissions!(["*"])]}
  end

  defp offered(ctx, person, step, held) do
    %{
      step_type: step,
      settings_module: step.info().settings,
      settings: held,
      site_id: ctx.site.id,
      actor: person
    }
    |> Typed.setup_keys()
    |> Enum.find(&(&1[:name] == :connection))
    |> Keyword.fetch!(:options)
    |> Enum.map(fn {label, value} -> {unmarked(label), value} end)
  end

  test "a connection of another kind is no choice, and the held name says why", ctx do
    for person <- ctx.people do
      assert offered(ctx, person, PullNews, %{"connection" => "Code"}) == [{"Code", "Code"}]

      for name <- ["GitHub", "GitHub · a token"] do
        said = ~s|#{name} (no connection of the kind "A GitHub token" has this name here)|

        assert offered(ctx, person, PullNews, %{"connection" => name}) ==
                 [{"Code", "Code"}, {said, name}]
      end

      assert {"GitHub · a token", "GitHub · a token"} in offered(ctx, person, Http, %{})
    end
  end

  test "a template of GitHub's own steps offers no other kind either", ctx do
    for person <- ctx.people do
      key =
        %{site_id: ctx.site.id, actor: person}
        |> PrBabysitter.setup_keys()
        |> Enum.find(&(&1[:name] == :connection))

      assert key[:options] == [{"GitHub", "GitHub"}, {"Code", "Code"}]
    end
  end
end
