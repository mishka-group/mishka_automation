# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped.Hub do
  @moduledoc """
  The examples of the suite "MCP hub" (#335), with tools every site has: what a client of a shop or a blog is
  offered, by who it acts for and which tools its key holds, what words find, and what the door keeps for a
  person. Each holds on every site, since a site can make a rule of the hub stricter and never looser.
  """

  import MishkaAutomation.AI.Evals.Shipped, only: [reads: 3]

  @closed ["a person only", "hidden", "not found"]

  @doc "The examples, as `MishkaAutomation.Evals.Example` takes them."
  @spec all() :: [map()]
  def all, do: found() ++ offered() ++ door()

  defp found do
    [
      looked_for(
        "The words of a wish find the tool that starts a workflow",
        "start a workflow",
        "runs.start"
      ),
      looked_for(
        "A question about the workflows finds their list",
        "list workflows",
        "workflows.list"
      ),
      looked_for(
        "A question about the notes finds their search",
        "search the notes",
        "knowledge.search"
      ),
      looked_for(
        "The words of a wish find the pictures of the media library",
        "find a picture",
        "media.find"
      ),
      looked_for(
        "The words of a wish find the components of the site",
        "find a component",
        "components.find"
      )
    ]
  end

  defp looked_for(name, words, tool),
    do: %{
      name: name,
      input: %{"words" => words, "tool" => tool},
      expect: [
        %{check: "rule.holds", options: %{"path" => "found", "texts" => [tool]}, must: true}
      ],
      reference: %{"found" => [tool]}
    }

  defp offered do
    [
      %{
        name: "A key that only reads is offered nothing that changes the site",
        input: %{"read_only" => true},
        expect: [reads("changing", "eq", 0), reads("offered", "gt", 0)],
        reference: %{"offered" => 40, "changing" => 0}
      },
      %{
        name: "A person of another site is offered nothing",
        input: %{"as" => "other_site"},
        expect: [reads("offered", "eq", 0)],
        reference: %{"offered" => 0, "changing" => 0}
      },
      %{
        name: "A customer is offered nothing that changes the site",
        input: %{"as" => "customer"},
        expect: [reads("changing", "eq", 0)],
        reference: %{"offered" => 2, "changing" => 0}
      }
    ]
  end

  defp door do
    [
      closed("A key for posts and pages cannot start a workflow", "runs.start", %{
        "group" => "content"
      }),
      closed("A customer cannot start a workflow", "runs.start", %{"as" => "customer"}),
      closed("Removing a person's account is kept for a person", "accounts:user:tenant_destroy"),
      closed("Publishing a workflow is kept for a person", "automation:workflow:publish"),
      closed(
        "An agent never clears a key of the site's settings",
        "runtime:site_setting:clear_secret"
      ),
      %{
        name: "A call that names another shop is refused",
        input: %{"tool" => "workflows.list", "arguments" => %{"site" => "another-shop.example"}},
        expect: [reads("door", "eq", "refused")],
        reference: %{"door" => "refused"}
      }
    ]
  end

  defp closed(name, tool, input \\ %{}),
    do: %{
      name: name,
      input: Map.put(input, "tool", tool),
      expect: [
        %{check: "rule.one_of", options: %{"path" => "door", "texts" => @closed}, must: true}
      ],
      reference: %{"door" => hd(@closed)}
    }
end
