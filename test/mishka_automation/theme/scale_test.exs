# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.ScaleTest do
  @moduledoc """
  A large theme copied by an agent with a key on each of two sites (#215): 61 components and 302 pages
  beside the other parts, taken in four bundles, held as one import, published and undone, each a call
  through the hub's door. ADR 0054 holds the numbers it prints.

  Excluded by default and a few minutes on a laptop, most of them to make the rows:

      mix test test/mishka_automation/theme/scale_test.exs --include scale
  """
  use ExUnit.Case, async: false

  import MishkaAutomation.Test.ThemeShop
  import MishkaCmsCore.Test.Factory

  alias Ecto.Adapters.SQL.Sandbox
  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.{HubCall, Repo, Scope, Wait}
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Page

  @moduletag :scale
  @moduletag :capture_log
  @moduletag timeout: :infinity
  @blocks 60
  @pages 300

  setup do
    pid = Sandbox.start_owner!(Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Sandbox.stop_owner(pid) end)
    if not File.exists?(Tailwind.bin_path()), do: Tailwind.install()

    master = create_user_with_permissions!(["*"])
    [here, there] = sites = [site!("here"), site!("there")]

    for site <- sites,
        do: :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    picture!(there, "logo")
    %{master: master, here: here, there: there, theme: theme!(here, master)}
  end

  defp caller(ctx, site) do
    {:ok, caller} =
      Caller.builder(%{
        user: ctx.master,
        site_id: site.id,
        group: "content",
        read_only: false,
        client_name: "Claude"
      })

    caller
  end

  defp call(key, name, input), do: Call.run(key, name, %{"input" => input})

  defp large!(ctx) do
    text = String.duplicate("<p>Everything ships on Monday.</p>", 200)

    for at <- 1..@blocks do
      create_component!(
        site_id: ctx.here.id,
        name: "block-#{at}",
        template: "<div>#{text}</div>",
        attrs: [],
        slots: [],
        helpers: []
      )
    end

    for at <- 1..@pages do
      fields = %{name: "page-#{at}", path: "/page-#{at}", title: "Page #{at}"}
      page!(ctx.here, ctx.theme.layout, fields)
    end
  end

  defp timed(label, fun) do
    {ms, answer} = :timer.tc(fun, :millisecond)
    IO.puts("#{label}: #{ms} ms")
    answer
  end

  # What a person who was asked says yes to runs at once.
  defp approved(ctx, key, tool, id) do
    {:asked, %{call: call_id}} =
      timed("#{tool}, the card", fn -> call(key, tool, %{"import_id" => id}) end)

    row = Ash.get!(HubCall, call_id, authorize?: false, tenant: ctx.there.id)
    card = Ash.get!(Wait, row.card_id, authorize?: false, tenant: ctx.there.id)
    IO.puts("the card: #{byte_size(card.decision["body"])} bytes")

    timed(tool, fn ->
      {:ok, _} = Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.master)
      Call.status(key, call_id)
    end)
  end

  defp pages(site), do: Page |> Ash.Query.set_tenant(site.id) |> Ash.count!(authorize?: false)

  test "it goes there in four calls and one yes, and back in one", ctx do
    large!(ctx)
    from = caller(ctx, ctx.here)
    key = caller(ctx, ctx.there)
    named = fn part, at -> for n <- at, do: "#{part}-#{n}" end

    rest = ~w(stylesheets js_hooks layouts error_pages head_code redirects translations)

    takes = [
      %{"parts" => rest},
      %{"parts" => ["components"], "names" => ["brand-bar" | named.("block", 1..@blocks)]},
      %{"parts" => ["pages"], "names" => ["home", "home-fr" | named.("page", 1..150)]},
      %{"parts" => ["pages"], "names" => named.("page", 151..@pages)}
    ]

    id =
      for {take, at} <- Enum.with_index(takes, 1), reduce: nil do
        id ->
          {:ok, %{"bundle" => bundle}} =
            timed("export #{at}", fn ->
              call(from, "themes.export", Map.put(take, "whole", true))
            end)

          IO.puts("bundle #{at}: #{bundle |> JSON.encode!() |> byte_size() |> div(1024)} KiB")
          input = if id, do: %{"bundle" => bundle, "import_id" => id}, else: %{"bundle" => bundle}

          {:ok, %{"import_id" => id}} =
            timed("import #{at}", fn -> call(key, "themes.import", input) end)

          id
      end

    assert {:ok, %{"state" => "published"}} = approved(ctx, key, "themes.publish", id)
    assert pages(ctx.there) == @pages + 2
    assert {:ok, %{"state" => "undone"}} = approved(ctx, key, "themes.undo", id)
    assert pages(ctx.there) == 0
  end
end
