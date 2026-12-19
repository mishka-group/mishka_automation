# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.JsonApiParityTest do
  @moduledoc """
  The hub answers what the JSON:API answers (#225): for every domain of the suite with
  `AshJsonApi.Domain` (the core's), each route's action is a hub tool or skipped with a reason,
  each read tool's `fields` take every field the JSON:API shows but a sensitive one, the hub's
  `include` takes every path of the resource's `includes`, and no path a site user reaches
  reads another site (`MishkaAutomation.Hub.Parity`). A gap still open is named in `@open`
  with what closes it; a new one fails here, named with its resource and action.
  """
  # The catalogue and the installer's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Hub.{Parity, Tool}

  # A calculation that needs an argument is not yet a field a read takes (#225 stage 5).
  @open for resource <- ~w(Component JsHook Layout),
            do:
              "mishka_cms_core MishkaCmsCore.Runtime.#{resource} :for_tenant_with_globals fields: version_preview"
  @open @open ++
          for(
            resource <- ~w(Media MediaCategory Page),
            do: "mishka_cms_core MishkaCmsCore.Runtime.#{resource} :read fields: version_preview"
          )

  test "every JSON:API route of the core is a hub call that answers what the route answers" do
    gaps = Parity.gaps()

    new = Parity.lines(gaps) -- @open
    assert new == [], "#{length(new)} gaps with the JSON:API:\n" <> Enum.join(new, "\n")
  end

  describe "the parity check" do
    test "finds a route whose action is no tool and not skipped" do
      domain = MishkaCmsCore.Runtime
      gaps = Parity.of([domain], [], [])

      assert Enum.any?(gaps, &(&1.kind == :route and &1.resource == MishkaCmsCore.Runtime.Site))
    end

    test "reads the paths of an includes list, each prefix its own path" do
      assert Parity.paths([:tags, comments: [:author, user: [:site]]]) == [
               [:tags],
               [:comments],
               [:comments, :author],
               [:comments, :user],
               [:comments, :user, :site]
             ]
    end

    test "a field the JSON:API shows is one a read's fields take, a sensitive one never" do
      resource = MishkaCmsCore.Accounts.User
      taken = Tool.field_names(%Tool{name: "parity:user", resource: resource, action: :read})

      for %{sensitive?: true, name: name} <- Ash.Resource.Info.attributes(resource) do
        refute name in Parity.json_fields(resource)
        refute name in taken
      end
    end
  end
end
