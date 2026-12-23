# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.ToolArgs do
  @moduledoc """
  The fields of a tool's Try it (#321): one gervaz form over a resource with no table, its one
  `:key_map` field drawing a control for each thing the tool takes
  (`MishkaAutomation.Hub.Page.ToolInputs`), as `MishkaAutomation.Decisions.AnswerForm` draws a
  card's form. Two pages open it: the hub's Try it (`MishkaAutomationWeb.Hub.Tryout`) and the one
  of a tool that changes things (`MishkaAutomationWeb.Hub.ToolTry`), which also asks as whom to
  call (`key`) and whether to run it or only to check it (`run`, the pressed button's).

  The page gives it `tool` (its name), `site_id`, `keys` (`ToolInputs.keys/1`), and what was typed
  last (`args`, `key`) in its `defaults`. Saving calls nothing: it finds the tool again as the
  person, on a site they may act on, and checks what was typed, by its schema and then by the
  tool's own action (`MishkaAutomation.Hub.DryRun.refused/3`). A refused field has one sentence
  under it, and the page brings the person to the first one
  (`MishkaAutomationWeb.Hub.Tryout.refused/2`); else the record carries the checked arguments (`checked`) and the page calls the tool
  through the hub's door, the one place that decides.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :hub_tool_args
      end

      source do
        actions do
          create :check
          read :read
        end

        access :update, false
      end

      fields do
        field :tool, :hidden
        field :site_id, :hidden

        field :args, :key_map do
          visible fn state -> state.defaults[:keys] not in [nil, []] end
          options fn state -> state.defaults[:keys] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "What it takes") end
          end
        end

        field :key, :select do
          visible fn state -> state.defaults[:key] != nil end

          options fn ->
            [
              {dgettext("mishka_gervaz", "A key that may change things"), "change"},
              {dgettext("mishka_gervaz", "A read-only key"), "read_only"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Call it as") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :check do
      description "Checks what was typed for a tool's Try it; nothing is called or saved."
      accept [:tool, :site_id, :args, :key, :run]
      manual MishkaAutomation.Hub.Page.ToolArgs.Check
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :tool, :string, allow_nil?: false, public?: true
    attribute :site_id, :uuid, allow_nil?: false, public?: true

    attribute :args, :map do
      public? true
      default %{}
      description "What was typed, by name; the form starts with it again."
    end

    attribute :checked, :map do
      default %{}
      description "The arguments the tool is called with."
    end

    attribute :key, :atom do
      public? true
      default :read_only
      constraints one_of: [:change, :read_only]
    end

    attribute :run, :atom do
      public? true
      default :call
      constraints one_of: [:call, :dry]
      description "Which of the window's buttons sent the form."
    end
  end
end

defmodule MishkaAutomation.Hub.Page.ToolArgs.Check do
  @moduledoc """
  Reads what was typed for a tool (`MishkaAutomation.Hub.Page.ToolArgs`) with the tool found again
  as the person (`MishkaAutomation.Hub.Catalog.verdict_of/4`): each value by the tool's schema, then
  all of them by its action, which writes nothing. A tool they do not reach is not told about here:
  what was typed goes on as it is, and the door refuses it.
  """
  use Ash.Resource.ManualCreate

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Hub.{Caller, Catalog, DryRun, Tool}
  alias MishkaAutomation.Hub.Page.ToolInputs

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)
    typed = form.args || %{}

    tool = tool(form, actor)

    with {:ok, args} <- read(tool, typed),
         [] <- refused(tool, args, form.site_id, actor) do
      {:ok, %{form | args: typed, checked: args}}
    else
      {:error, refused} -> {:error, Enum.map(refused, &error/1)}
      refused -> {:error, refused}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp tool(form, actor) do
    with {:ok, caller} <-
           Caller.builder(%{user: actor, site_id: form.site_id, group: "all", read_only: false}),
         {_offered, tool, _verdict} <- Catalog.verdict_of(caller, "all", form.tool) do
      tool
    else
      _not_reached -> nil
    end
  end

  defp read(nil, typed), do: {:ok, typed}
  defp read(tool, typed), do: ToolInputs.read(tool, typed)

  # What the action refuses of the fields the form draws; the door says the rest.
  defp refused(nil, _args, _site_id, _actor), do: []

  defp refused(tool, args, site_id, actor) do
    drawn = for input <- ToolInputs.of(tool), do: input.name
    {tenant, args} = Tool.on_site(tool, site_id, args)

    for error <- DryRun.refused(tool, args, actor: actor, tenant: tenant),
        to_string(error.field) in drawn,
        do: Ash.Error.set_path(error, :args)
  end

  defp error(%{field: name, message: message}),
    do: InvalidAttribute.exception(field: name, path: [:args], message: message)
end
