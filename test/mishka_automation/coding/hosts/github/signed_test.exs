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

  defp need(ctx, person, held) do
    with {"connection", said} <-
           PullNews.setup_need(%{site_id: ctx.site.id, actor: person, held: held}),
         do: unmarked(said)
  end

  test "a connection of another kind is no choice, and a line names it with the kind it takes",
       ctx do
    for person <- ctx.people do
      assert offered(ctx, person, PullNews, %{"connection" => "Code"}) == [{"Code", "Code"}]

      assert need(ctx, person, %{"connection" => "Code"}) == nil
      assert need(ctx, person, %{}) == nil
      takes = ~s|This step takes only the kind "A GitHub token"|

      for {name, said} <- [
            {"GitHub", ~s|This site has no connection "GitHub". #{takes}|},
            {"GitHub · a token",
             ~s|"GitHub · a token" is a connection of the kind "A bearer token". #{takes}|}
          ] do
        assert offered(ctx, person, PullNews, %{"connection" => name}) ==
                 [{"Code", "Code"}, {name, name}]

        assert need(ctx, person, %{"connection" => name}) =~ said
      end

      assert {"GitHub · a token", "GitHub · a token"} in offered(ctx, person, Http, %{})
    end
  end

  test "a site with a connection to GitHub of another kind alone hears of it before anything is held",
       ctx do
    site = automation_site(%{})
    opts = [actor: site.admin, tenant: site.site.id]

    assert need(site, site.admin, %{}) =~ "This site has no connection to GitHub."

    for {name, base} <- [
          {"Another", "https://api.example.com"},
          {"Ours", "https://api.github.com"}
        ] do
      MishkaAutomation.create_connection!(
        %{name: name, kind: "bearer", secret: "a-plain-token-of-the-test", base_url: base},
        opts
      )
    end

    assert need(site, site.admin, %{}) =~ ~s|"Ours" is a connection of the kind "A bearer token".|
    refute need(ctx, ctx.admin, %{})
  end

  test "a template of GitHub's own steps offers no other kind either, and picks the only one",
       ctx do
    for person <- ctx.people do
      key =
        %{site_id: ctx.site.id, actor: person}
        |> PrBabysitter.setup_keys()
        |> Enum.find(&(&1[:name] == :connection))

      assert key[:options] == [{"Code", "Code"}]
    end
  end
end
