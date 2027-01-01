# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.StartLevelTest do
  @moduledoc """
  The level a workflow made from a shipped template starts at, read from the steps it makes: 2 only
  when its own approval asks a person before anything changes. The rule is held for every template of
  the gallery, a new one included, and for the drafts that must not have it.
  """
  # The blog, the documentation and the tools they add are plugins of the node.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.StartLevel
  alias MishkaAutomation.Test.{BlogDesk, DocumentDesk}
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Workflow.Draft

  @asks_first ~w(watch_site call_after_approval share_post check_receipts url_to_draft describe_images
                 newsletter_draft release_notes check_issues share_mastodon)

  describe "the templates of the gallery" do
    setup do
      BlogDesk.install!()
      DocumentDesk.install!()
      site = create_site!()
      admin = create_user_with_permissions!(["admin:dashboard:*"], site_id: site.id)

      shipped =
        for %{origin: {:module, _module}} = entry <-
              Template.list(%{site_id: site.id, actor: admin}) do
          {:ok, answers} = Template.answers(entry, %{})
          {:ok, draft} = entry |> Template.draft(answers) |> Draft.compile(site.id)
          {entry, draft, Template.start_level(entry, %{}, site.id)}
        end

      %{site: site, shipped: shipped}
    end

    test "those whose approval stands before every change start at level 2, the others at 1",
         ctx do
      assert length(ctx.shipped) > length(@asks_first)
      starts = for {entry, _draft, 2} <- ctx.shipped, do: entry.key
      assert Enum.sort(starts) == Enum.sort(@asks_first)
    end

    test "at level 2 no way leads to a change but through the yes of an approval", ctx do
      for {entry, draft, 2} <- ctx.shipped do
        by_id = Map.new(draft["steps"], &{&1["id"], &1})
        changing = for {id, step} <- by_id, Gate.of(step, ctx.site.id).effect != :none, do: id

        starts =
          [hd(draft["steps"])["id"] | Enum.map(draft["triggers"], & &1["entry"])]
          |> Enum.reject(&is_nil/1)

        unasked = Enum.reduce(starts, [], &walk(&1, draft["edges"], by_id, &2))
        assert changing -- unasked == changing, "#{entry.key} changes something nobody approved"
      end
    end

    test "at level 2 a run asks with its approval steps and no card more", ctx do
      for {entry, draft, 2} <- ctx.shipped do
        by_id = Map.new(draft["steps"], &{&1["id"], &1})
        let = by_id |> Map.keys() |> Enum.flat_map(&Gate.lets(&1, by_id, Gate.ways(draft)))

        for {id, step} <- by_id do
          says = Gate.decide(2, Gate.of(step, ctx.site.id), id in let)
          refute says == :ask, "#{entry.key}: \"#{id}\" asks on a card of its own"
        end
      end
    end

    # Every step a run may come to from `id`, the way out of an approval's yes left out.
    defp walk(id, edges, by_id, seen) do
      ways =
        for %{"from" => ^id} = edge <- edges,
            by_id[id]["type"] != "approval" or edge["on"] != "approved",
            to <- [edge["to"], edge["exhausted_to"]],
            is_binary(to),
            do: to

      if id in seen, do: seen, else: Enum.reduce(ways, [id | seen], &walk(&1, edges, by_id, &2))
    end
  end

  describe "a draft" do
    test "that asks before it changes anything starts at level 2" do
      assert level([read(), approval(), change()]) == 2
    end

    test "starts at level 1 when it changes something first, or asks nobody" do
      assert level([change(), approval(), change("again")]) == 1
      assert why([change(), approval(), change("again")]) == {:changes_first, "change"}
      assert why([read(), change()]) == :no_yes
      assert why([read(), approval(), change()]) == nil
      assert level([read(), change()]) == 1
    end

    test "starts at level 1 when silence is a yes to its approval" do
      silent = put_in(approval(), ["settings", "on_timeout"], "approve")
      assert level([read(), silent, change()]) == 1
    end

    test "starts at level 1 when a no leads to a change, or the way around the approval does" do
      groups = for key <- ~w(ask yes no), do: %{"key" => key, "name" => key}

      steps = [
        in_group(approval(), "ask"),
        in_group(change(), "yes"),
        in_group(change("no"), "no")
      ]

      yes = %{"from" => "ask", "to" => "yes", "on" => "approved"}
      no = %{"from" => "ask", "to" => "no", "on" => "rejected"}

      assert level(steps, %{"groups" => groups, "pipes" => [yes, no]}) == 1

      told = List.replace_at(steps, 2, in_group(read(), "no"))
      assert level(told, %{"groups" => groups, "pipes" => [yes, no]}) == 2
    end

    test "starts at level 1 when a step of a risk class or one nobody knows comes first" do
      assert level([Map.put(read(), "risk_class", "payments"), approval()]) == 1
      assert level([Map.put(read(), "type", "gone.step"), approval(), change()]) == 1
    end

    test "that cannot be read starts at level 1" do
      assert StartLevel.of(%{"steps" => "none"}, nil) == 1
      assert StartLevel.of(%{}, nil) == 1
      assert StartLevel.why(%{}, nil) == :no_yes
    end

    defp level(steps, more \\ %{}), do: steps |> drawn(more) |> StartLevel.of(nil)
    defp why(steps), do: steps |> drawn(%{}) |> StartLevel.why(nil)

    defp drawn(steps, more) do
      %{
        "meta" => %{"name" => "One"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => steps
      }
      |> Map.merge(more)
    end

    defp in_group(step, group), do: %{step | "group" => group}
    defp read, do: http("read", "GET")
    defp change(id \\ "change"), do: http(id, "POST")

    defp http(id, method) do
      settings = %{"url" => "https://example.com", "method" => method}

      %{
        "id" => id,
        "group" => "main",
        "type" => "http",
        "name" => id,
        "settings" => settings
      }
    end

    defp approval do
      settings = %{"prompt" => "Go on?", "answered_by" => ["role:publisher"]}

      %{
        "id" => "ok",
        "group" => "main",
        "type" => "approval",
        "name" => "Approve",
        "settings" => settings
      }
    end
  end
end
