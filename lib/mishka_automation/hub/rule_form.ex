# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RuleForm do
  @moduledoc """
  The "Add a rule" window of the hub card (#193, stage 6): one gervaz form over a resource with no
  table, saved through `MishkaAutomation.ToolChange :rule` (`MishkaAutomation.Hub.Rules.add/3`'s
  action), so the setting and its line of the activity log are kept together.

  Its fields: the tools it covers (searched and ticked, `MishkaAutomationWeb.Templates.ToolsPick`;
  every tool of the hub for All sites) or every tool, what the rule does (Asks first, Read only,
  Only a person, Never) and, for Only a person, what a person does, else why the rule is there
  (`why`, optional): either is the rule's `line`, shown in the rules table's Why column, and an
  added rule's why is also the reason its line of the activity log keeps. An Edit shows the
  rule's line in the same field and asks why the change (`reason`) when it loosens. It saves for the site in its
  `defaults` (`site_id`), or for every site when a master is on All sites (`all_sites: true`).
  With a `target` in its defaults (`"mcp:<id>"` or `"key:<id>"`, the Rules tab of one MCP or one
  key, stage 8) it adds the rules to that row instead (`MishkaAutomation.Hub.Rules.Row.add/3`),
  checked the same way (`MishkaAutomation.Resources.Changes.HubRuleChanged.form_rules/3`).
  A refused rule says why in one sentence under the field, and nothing is saved.

  ## Test ids

  `hub-rule-window`, `hub-rule-save` (the window, `MishkaAutomationWeb.Hub.RuleWindow`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Hub.RuleWindow
  alias MishkaAutomationWeb.Templates.ToolsPick

  mishka_gervaz do
    form do
      identity do
        name :hub_rule
      end

      source do
        actions do
          create :add
          read :read
        end

        access :update, false
      end

      fields do
        field :site_id, :hidden
        field :target, :hidden

        field :every, :toggle do
          default false
          visible &RuleWindow.adding?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Every tool") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One rule for every tool of the hub, the ones still to come too."
              )
            end
          end
        end

        field :tools, ToolsPick do
          visible &RuleWindow.picking?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "The tools it covers") end

            description fn ->
              dgettext("mishka_gervaz", "One rule for each tool you tick, up to 20 at a time.")
            end
          end
        end

        field :cap, :choice_cards do
          required true
          default "ask"
          options &RuleWindow.cap_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What it does") end
          end
        end

        field :line, :text do
          max_length 300
          visible &RuleWindow.person?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What a person does") end
            placeholder fn -> dgettext("mishka_gervaz", "Refund an order") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The line on the hub card, and what an agent is told. For one tool its summary is used when left empty."
              )
            end
          end
        end

        field :why, :text do
          max_length 300
          visible &RuleWindow.why?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Why this rule") end
            placeholder fn -> dgettext("mishka_gervaz", "Projects change only by hand") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Optional. The rules table shows it under Why, and the activity log keeps it."
              )
            end
          end
        end

        field :reason, :text do
          max_length 500
          visible &RuleWindow.editing?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Why the change") end
            placeholder fn -> dgettext("mishka_gervaz", "Agents may start runs again") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Needed when the change gives agents more freedom; the activity log keeps it."
              )
            end
          end
        end
      end

      events MishkaAutomationWeb.Templates.ToolsPick

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :add do
      accept [:site_id, :target, :tools, :every, :cap, :line, :why, :reason]
      manual MishkaAutomation.Hub.RuleForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true

    attribute :target, :string,
      public?: true,
      constraints: [max_length: 60, match: ~r/^(mcp|key|rule):[0-9a-f-]{36}$/]

    attribute :tools, {:array, :string}, public?: true, default: []
    attribute :every, :boolean, public?: true, default: false

    attribute :cap, :atom,
      public?: true,
      constraints: [one_of: [:ask, :read_only, :person, :never]]

    attribute :line, :string, public?: true
    attribute :why, :string, public?: true, constraints: [max_length: 300]
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
  end
end

defmodule MishkaAutomation.Hub.RuleForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Hub.RuleForm` through `MishkaAutomation.ToolChange :rule` as the actor,
  for the form's site (nil: every site, a master only). The rules it kept ride in the record's
  metadata (`__metadata__.rules`).
  """
  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Hub.Rule
  alias MishkaAutomation.Hub.Rules.Row
  alias MishkaAutomation.Resources.Changes.HubRuleChanged

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    case Changeset.get_attribute(changeset, :target) do
      "mcp:" <> id -> on_row(changeset, actor, {:mcp, id})
      "key:" <> id -> on_row(changeset, actor, {:key, id})
      "rule:" <> id -> on_edit(changeset, actor, id)
      _site -> on_site(changeset, actor)
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp on_row(changeset, actor, {kind, _id} = row) do
    site_id = Changeset.get_attribute(changeset, :site_id)
    source = if kind == :mcp, do: :mcp, else: :key

    args = %{
      tools: Changeset.get_attribute(changeset, :tools) || [],
      every: Changeset.get_attribute(changeset, :every) == true,
      cap: Changeset.get_attribute(changeset, :cap),
      line: line(changeset)
    }

    with {:ok, rules} <- HubRuleChanged.form_rules(args, site_id, source),
         {:ok, _row} <- Row.add(actor, row, Enum.map(rules, &Rule.kept/1)) do
      record = struct(changeset.resource, %{id: Ash.UUID.generate(), site_id: site_id})
      {:ok, Ash.Resource.put_metadata(record, :rules, rules)}
    else
      {:error, {field, message}} when is_atom(field) and is_binary(message) ->
        {:error, InvalidAttribute.exception(field: field, message: message)}

      {:error, message} when is_binary(message) ->
        {:error, InvalidAttribute.exception(field: :tools, message: message)}

      {:error, error} ->
        {:error, error}
    end
  end

  # An Edit of a kept rule of the site (or of All sites): what it does and its line; its tool stays.
  defp on_edit(changeset, actor, id) do
    site_id = Changeset.get_attribute(changeset, :site_id)

    attrs = %{
      cap: Changeset.get_attribute(changeset, :cap),
      line: line(changeset),
      reason: Changeset.get_attribute(changeset, :reason)
    }

    case MishkaAutomation.Hub.Rules.change(actor, site_id, id, attrs) do
      :ok ->
        {:ok, struct(changeset.resource, %{id: id, site_id: site_id, cap: attrs.cap})}

      {:error, %Ash.Error.Invalid{errors: [first | _rest]}} ->
        {:error,
         InvalidAttribute.exception(
           field: edit_field(first),
           message: Map.get(first, :message) || Exception.message(first)
         )}

      {:error, error} ->
        {:error, error}
    end
  end

  # A rule's line: what a person does for Only a person, else why the rule is there.
  defp line(changeset) do
    case Changeset.get_attribute(changeset, :cap) do
      :person -> Changeset.get_attribute(changeset, :line)
      _other -> Changeset.get_attribute(changeset, :why)
    end
  end

  defp edit_field(%{field: field}) when field in [:cap, :line, :reason], do: field
  defp edit_field(_error), do: :cap

  defp on_site(changeset, actor) do
    site_id = Changeset.get_attribute(changeset, :site_id)

    input = %{
      kind: :rule_added,
      tools: Changeset.get_attribute(changeset, :tools) || [],
      every: Changeset.get_attribute(changeset, :every) == true,
      cap: Changeset.get_attribute(changeset, :cap),
      line: line(changeset),
      reason: Changeset.get_attribute(changeset, :why)
    }

    MishkaAutomation.ToolChange
    |> Changeset.for_create(:rule, input, actor: actor, tenant: site_id)
    |> Ash.create()
    |> case do
      {:ok, line} ->
        record =
          struct(changeset.resource, %{id: Ash.UUID.generate(), site_id: site_id, cap: input.cap})

        {:ok, Ash.Resource.put_metadata(record, :rules, line.__metadata__.rules)}

      {:error, %Ash.Error.Invalid{errors: [first | _rest]}} ->
        {:error,
         InvalidAttribute.exception(
           field: field(first),
           message: Map.get(first, :message) || Exception.message(first)
         )}

      {:error, error} ->
        {:error, error}
    end
  end

  defp field(%{field: :rule}), do: :tools
  defp field(%{field: field}) when field in [:tools, :cap, :line, :reason], do: field
  defp field(_error), do: :tools
end
