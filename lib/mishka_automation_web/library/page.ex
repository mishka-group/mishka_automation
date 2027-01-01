# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Page do
  @moduledoc """
  What the Library (#35) reads, and its words: the step types every installed plugin registers
  (`MishkaAutomation.Plugins`, kind `:step_types`) on their shelves (the step families), how many
  workflows hold each one, the ones workflows hold that no plugin brings, and the tools an AI step
  or a bot may call (`MishkaAutomation.Hub.Catalog.library/1`, the ones the MCP hub page counts)
  with what each may do on the site (`MishkaAutomation.Settings.StandIns.tool_policies/1`).

  The numbers are the site's: a site admin's own, a master's picked site, or every site for a
  master on All sites. They are counts, read as the system for a page the library area opens,
  as the One step type page reads its numbers (`MishkaAutomation.StepType.Page.Numbers`).

  ## Queries

    * `step_types/1`: one read of the workflows' `step_types` (archived ones left out) and one of
      the site's step type switches; the registry and the families are no query.
    * `tools/1`: the registry (no query), the site's outside servers (one query), the site's two
      tool settings, read from the core's settings, and how much each tool is used (two queries,
      `MishkaAutomation.Tools.Use`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.{Catalog, Numbers, Rules}
  alias MishkaAutomation.{PlainWords, Plugins, StepFamily, StepTypeSwitch, Tools, Workflow}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools.Use

  @per 10
  @top 6
  @tiles_per 11
  @shelves_per 4

  @doc "How many tools a page of the Tools table shows."
  @spec per() :: pos_integer()
  def per, do: @per

  @typedoc "One step type as the Library draws it."
  @type step_type :: %{
          key: String.t(),
          label: String.t(),
          summary: String.t(),
          risk: atom(),
          shelf: String.t(),
          off?: boolean(),
          missing?: boolean(),
          used: non_neg_integer()
        }

  ## Step types

  @doc """
  The step types of `site_id` (nil: every site): `%{types: [step_type], shelves: [shelf],
  top: [step_type], missing: [step_type], workflows: count}`. A shelf is
  `%{key:, label:, tone:, count:}`, a family's with its `summary` (the shelf's tooltip), in the
  families' order with `ai` moved after `messages`, as the Library's design board orders its
  groups (Flow, Core, Messages, CMS, AI, Knowledge; the builder's palette keeps the families'
  own order, AI second, as its board does), then `other` (the step types no family claims, `MishkaAutomation.StepFamily.claim/2`),
  `engine` (the steps a group's rules make) and `missing`; `top` the
  six held by the most workflows; `missing` the keys workflows hold that no plugin brings;
  `workflows` how many workflows were read (archived ones left out).
  """
  @spec step_types(String.t() | nil) :: map()
  def step_types(site_id) do
    held = workflows(site_id)
    used = held |> Enum.flat_map(& &1.step_types) |> Enum.frequencies()
    off = off(site_id)
    modules = Plugins.all(:step_families)
    families = families(modules)

    installed =
      for module <- Plugins.all(:step_types) do
        info = module.info()
        shelf = info |> StepFamily.claim(modules) |> shelf_of(info)

        %{
          key: info.key,
          label: info.label,
          summary: summary(shelf, info, modules),
          risk: risk(info),
          shelf: shelf,
          off?: MapSet.member?(off, info.key),
          missing?: false,
          used: Map.get(used, info.key, 0)
        }
      end

    keys = MapSet.new(installed, & &1.key)

    missing =
      for {key, count} <- used, not MapSet.member?(keys, key) do
        %{
          key: key,
          label: PlainWords.step_type(key),
          summary: gettext("No installed plugin brings this step type."),
          risk: :missing,
          shelf: "missing",
          off?: false,
          missing?: true,
          used: count
        }
      end
      |> Enum.sort_by(& &1.key)

    types = installed ++ missing

    %{
      types: types,
      shelves: shelves(families, types),
      top: types |> Enum.filter(&(&1.used > 0)) |> Enum.sort_by(&(-&1.used)) |> Enum.take(@top),
      missing: missing,
      workflows: length(held)
    }
  end

  defp families(modules) do
    for module <- modules do
      info = module.info()
      %{key: info.key, label: info.label, summary: info.summary, tone: info.tone}
    end
  end

  # The shelf of a step type: its family's, the engine's for a step a group's rules make, else
  # Other steps (`MishkaAutomation.StepFamily.claim/2`).
  defp shelf_of(nil, info) do
    case StepFamily.made?(info) do
      true -> "engine"
      false -> "other"
    end
  end

  defp shelf_of(family, _info), do: Plugins.key(family)

  # The tile's tooltip of an unclaimed step type says why it is on Other steps.
  defp summary("other", info, modules),
    do: info.summary <> " " <> StepFamily.unclaimed_text(info, modules)

  defp summary(_shelf, info, _modules), do: info.summary

  defp shelves(families, types) do
    counts = Enum.frequencies_by(types, & &1.shelf)

    (designed(families) ++
       [
         %{
           key: "other",
           label: gettext("Other steps"),
           summary: gettext("Step types no step family claims."),
           tone: :engine
         },
         %{key: "engine", label: gettext("Engine"), tone: :engine},
         %{key: "missing", label: gettext("Not installed"), tone: :missing}
       ])
    |> Enum.map(&Map.put(&1, :count, Map.get(counts, &1.key, 0)))
    |> Enum.filter(&(&1.count > 0))
  end

  # The Library's board puts AI after Messages; with no Messages family the families keep their order.
  defp designed(families) do
    with {[ai], others} <- Enum.split_with(families, &(&1.key == "ai")),
         at when is_integer(at) <- Enum.find_index(others, &(&1.key == "messages")) do
      List.insert_at(others, at + 1, ai)
    else
      _kept -> families
    end
  end

  # The risk class of a step type, from what it does outside the run (`effect`), a check that
  # only reads (`kind: :check`) being a read.
  defp risk(%{effect: :undoable}), do: :change
  defp risk(%{effect: :outside}), do: :outside
  defp risk(%{effect: :permanent}), do: :person
  defp risk(%{kind: :check}), do: :read
  defp risk(_info), do: :flow

  # The step type keys of each workflow its people see, archived ones left out, as a step type's own
  # page counts them (`MishkaAutomation.Workflow`'s `:holding_step_type`): one read.
  defp workflows(site_id) do
    site_id
    |> held()
    |> Ash.Query.select([:step_types])
    |> Ash.Query.unset([:load])
    |> Ash.read!(authorize?: false, page: false)
  end

  defp held(site_id) do
    Workflow
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> on_site(site_id)
    |> Ash.Query.filter(state != :archived and listed)
  end

  defp on_site(query, nil), do: query
  defp on_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp off(nil), do: MapSet.new()

  defp off(site_id) do
    StepTypeSwitch
    |> Ash.Query.filter(off == true)
    |> Ash.Query.select([:key])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> MapSet.new(& &1.key)
  end

  @doc """
  The shelves the Step types card draws (#192), from `shelves` that each hold the `items` that
  match the chips and the search, in their order (empty shelves left out): the first
  `shelf_pages` pages of 4 shelves, all of them once 6 or fewer remain, and on each shelf the
  first pages of 11 tiles its key has in `tile_pages` (1 when not named), all of them once 12 or
  fewer remain. Answers `%{shelves:, more:}`: `more` the shelves left out, and each shelf with
  `items` cut, `more` its tiles left out, `matched` how many match and `first_new` the index of
  the tile its last page began with (nil on its first page), which the page moves the focus to: 0 on the
  first shelf the last press for more shelves brought. No query: it slices what is read.
  """
  @spec paged([map()], pos_integer(), %{String.t() => pos_integer()}) :: %{
          shelves: [map()],
          more: non_neg_integer()
        }
  def paged(shelves, shelf_pages, tile_pages) do
    shown = shown(length(shelves), shelf_pages, @shelves_per, @shelves_per + 2)

    %{
      shelves:
        shelves
        |> Enum.take(shown)
        |> Enum.map(&tiles(&1, Map.get(tile_pages, &1.key, 1)))
        |> begins_at(shelf_pages),
      more: length(shelves) - shown
    }
  end

  defp begins_at(shelves, 1), do: shelves

  defp begins_at(shelves, pages),
    do: List.update_at(shelves, @shelves_per * (pages - 1), &%{&1 | first_new: &1.first_new || 0})

  defp tiles(%{items: items} = shelf, pages) do
    matched = length(items)
    shown = shown(matched, pages, @tiles_per, @tiles_per + 1)

    Map.merge(shelf, %{
      items: Enum.take(items, shown),
      more: matched - shown,
      matched: matched,
      first_new: first_new(pages)
    })
  end

  defp first_new(1), do: nil
  defp first_new(pages), do: @tiles_per * (pages - 1)

  # How many of `total` a list shows after `pages` pages of `per`: all of them once `all_within`
  # or fewer remain before the last page.
  defp shown(total, pages, per, all_within) do
    case total - per * (pages - 1) <= all_within do
      true -> total
      false -> per * pages
    end
  end

  @doc "How many tiles a page of a shelf adds."
  @spec tiles_per() :: pos_integer()
  def tiles_per, do: @tiles_per

  @doc "Whether `type` matches the words `q` (its key, its title or what it does)."
  @spec step_hit?(map(), String.t() | nil) :: boolean()
  def step_hit?(_type, nil), do: true
  def step_hit?(type, q), do: hit?([type.key, type.label, type.summary], q)

  @doc "The risk chips of the step types: `[{value, label}]`."
  @spec risks() :: [{String.t(), String.t()}]
  def risks do
    [
      {"all", gettext("All")},
      {"flow", gettext("No side effect")},
      {"read", gettext("Read")},
      {"change", gettext("Change")},
      {"outside", gettext("Outside")},
      {"person", gettext("Always a person")},
      {"missing", gettext("Missing")}
    ]
  end

  @doc "Whether `type` is in the risk class `risk` (`\"all\"` holds every one)."
  @spec risk_hit?(map(), String.t()) :: boolean()
  def risk_hit?(_type, "all"), do: true
  def risk_hit?(%{risk: risk}, value), do: Atom.to_string(risk) == value

  @doc "The colour of a risk class's strip."
  @spec strip(atom()) :: String.t()
  def strip(:flow), do: "bg-[#cfcdc6]"
  def strip(:read), do: "bg-[#1f9d6b]"
  def strip(:change), do: "bg-[#5a7be0]"
  def strip(:outside), do: "bg-[#6d69e6]"
  def strip(_risky), do: "bg-[#c8546d]"

  @doc "The colour of a risk class's bar in Used the most: a step with no side effect is indigo."
  @spec bar(atom()) :: String.t()
  def bar(:flow), do: "bg-[#8b87ea]"
  def bar(risk), do: strip(risk)

  @doc "A shelf's tile `{classes, icon}`, by its family's tone."
  @spec shelf_tile(atom()) :: {String.t(), String.t()}
  def shelf_tile(:trigger), do: {"bg-[#e9f6ef] text-[#177a53]", "bolt"}
  def shelf_tile(:human), do: {"bg-[#fdf3dc] text-[#8a5a00]", "user"}
  def shelf_tile(:cms), do: {"bg-[#fbf0e3] text-[#8a5a00]", "doc"}
  def shelf_tile(:ai), do: {"bg-[#eeedfb] text-[#4f4bcc]", "spark"}
  def shelf_tile(:checks), do: {"bg-[#eef1fb] text-[#3d55b8]", "beaker"}
  def shelf_tile(:message), do: {"bg-[#eef1fb] text-[#3d55b8]", "chat"}
  def shelf_tile(:missing), do: {"bg-[#fbeef1] text-[#a23a52]", "warn"}
  def shelf_tile(:engine), do: {"bg-[#f2f1ec] text-[#5c5a54]", "grid"}
  def shelf_tile(_action), do: {"bg-[#f2f1ec] text-[#5c5a54]", "flow"}

  @doc "The ink of a tile's key, by its shelf's tone."
  @spec key_ink(atom()) :: String.t()
  def key_ink(tone), do: tone |> shelf_tile() |> elem(0) |> String.split(" ") |> List.last()

  ## Tools

  @doc """
  The tools of `site_id`, each with what it may do there (`policy`), whether it is `off?`, whether
  the site offers it (`offered?`, `MishkaAutomation.Hub.Catalog.on_site/2`: the set the MCP hub
  page counts) and how much it is used (`use`, its calls today, the workflows that call it and
  the agents that called it through the hub, on every site for a master on All sites, `MishkaAutomation.Tools.Use.library/3`, four queries): the tools that can be called and the
  site's outside servers' (`MishkaAutomation.Hub.Catalog.library/1`, one query, the set the MCP
  hub page counts) with the site's own choices (`chosen?`), and the rule that caps each for every caller
  (`cap`, `MishkaAutomation.Hub.Rules.cap/2`, no query) or nil. A site user `viewer` reads no
  master's tool (`MishkaAutomation.Hub.Catalog.seen_by/2`), as on the hub page.
  """
  @spec tools(String.t() | nil, map() | nil) :: [map()]
  def tools(site_id, viewer) do
    policies = StandIns.tool_policies(site_id)
    off = StandIns.tools_off(site_id)
    tools = site_id |> Catalog.library() |> Catalog.seen_by(viewer)
    offered = tools |> Catalog.on_site(site_id) |> MapSet.new(& &1.name)
    uses = tools |> Enum.map(& &1.name) |> Use.library(Numbers.scope(viewer, site_id))
    rules = Rules.of(site_id)

    for tool <- tools do
      policy = policy(tool, policies)

      tool
      |> Map.from_struct()
      |> Map.merge(%{
        tool: tool,
        policy: policy,
        chosen?: is_map_key(policies, tool.name),
        off?: MapSet.member?(off, tool.name),
        offered?: MapSet.member?(offered, tool.name),
        cap: Rules.cap(rules, tool),
        use: Map.get(uses, tool.name, %{calls: 0, workflows: 0, agents: 0})
      })
    end
  end

  @doc "What `tool` may do on a site whose choices are `policies`: a locked tool keeps its own, and an outside one its server changed since it was let run alone asks first."
  @spec policy(Tools.t(), map()) :: atom()
  def policy(%Tools{} = tool, policies), do: StandIns.policy_of(tool, policies)

  @doc """
  The tools that pass the default filter `pol` (`"all"`, `"ask"`, `"never"`, `"person"`: a
  person's, `person?/1`), the source `source` and the words `q`.
  """
  @spec filter_tools([map()], String.t(), String.t(), String.t() | nil) :: [map()]
  def filter_tools(tools, pol, source, q) do
    Enum.filter(tools, fn tool ->
      policy_hit?(tool, pol) and (source == "all" or tool.source == source) and
        tool_hit?(tool, q)
    end)
  end

  defp policy_hit?(_tool, "all"), do: true
  defp policy_hit?(%{policy: :ask} = tool, "ask"), do: not person?(tool)
  defp policy_hit?(tool, "person"), do: person?(tool)
  defp policy_hit?(%{policy: :never} = tool, "never"), do: not person?(tool)
  defp policy_hit?(_tool, _pol), do: false

  @doc """
  Whether a person runs `tool` and an agent never does: it is locked to a person (`:person`
  risk), or the strictest rule on it for everyone (`cap`, else its own `rule`) keeps it for a
  person (#201). It counts as a person's, not as Never or held back.
  """
  @spec person?(map()) :: boolean()
  def person?(%{locked?: true}), do: true
  def person?(%{cap: %{cap: cap}}), do: cap == :person
  def person?(%{rule: rule}), do: rule == :person
  def person?(_tool), do: false

  @doc "Whether `tool` matches the words `q` (its name, what it does or where it comes from)."
  @spec tool_hit?(map(), String.t() | nil) :: boolean()
  def tool_hit?(_tool, nil), do: true

  def tool_hit?(tool, q),
    do: hit?([tool.name, Tools.name_of(tool.name), tool.summary, tool.source], q)

  @doc "Whether `tool`'s name, its id or the one people read, holds `q`, case ignored; every tool when there is no `q`."
  @spec name_hit?(map(), String.t() | nil) :: boolean()
  def name_hit?(_tool, nil), do: true
  def name_hit?(tool, q), do: hit?([tool.name, Tools.name_of(tool.name)], q)

  @doc "The page `page` of `items`, and how many pages there are: `{items, pages}`."
  @spec page([term()], pos_integer()) :: {[term()], pos_integer()}
  def page(items, page) do
    pages = max(1, ceil(length(items) / @per))
    page = page |> max(1) |> min(pages)
    {Enum.slice(items, (page - 1) * @per, @per), pages}
  end

  @doc "The look of a risk pill: `{label, classes}`."
  @spec risk_pill(atom()) :: {String.t(), String.t()}
  def risk_pill(:read), do: {Tools.risk_label(:read), "bg-[#edf7f1] text-[#177a53]"}
  def risk_pill(:change), do: {Tools.risk_label(:change), "bg-[#eef1fb] text-[#3d55b8]"}
  def risk_pill(:outside), do: {Tools.risk_label(:outside), "bg-[#f2f1fc] text-[#4f4bcc]"}
  def risk_pill(risk), do: {Tools.risk_label(risk), "bg-[#fbeef1] text-[#a23a52]"}

  @doc "The look of a chosen policy button."
  @spec policy_on(atom()) :: String.t()
  def policy_on(:alone), do: "bg-[#edf7f1] text-[#177a53]"
  def policy_on(:ask), do: "bg-[#fdf3dc] text-[#8a5a00]"
  def policy_on(:never), do: "bg-[#fbeef1] text-[#a23a52]"

  @doc "What a policy means, as its card says it."
  @spec policy_text(atom()) :: String.t()
  def policy_text(:alone), do: gettext("It runs without asking. The call is still logged.")

  def policy_text(:ask),
    do: gettext("A person gets a decision card before each call, at every level.")

  def policy_text(:never), do: gettext("It cannot be called on this site, by anyone.")

  defp hit?(texts, q) do
    words = String.downcase(q)
    Enum.any?(texts, &(is_binary(&1) and String.contains?(String.downcase(&1), words)))
  end
end
