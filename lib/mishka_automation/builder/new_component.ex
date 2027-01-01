# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.NewComponent do
  @moduledoc """
  A component the assistant of the page editor makes new for the site (#412, the hub's `components.add`):
  markup and its attributes, and nothing else. It always asks a person first
  (`MishkaAutomation.Hooks.HubDefaultRules`), on a card that shows the markup and what it draws
  (`MishkaAutomationWeb.Builder.NewComponent`).

    * **Never one that is there.** A name the site has, a shared component has, or an archived one of the
      site had is refused: the site's own stands before a shared one of its name, so a second one would
      change every page that uses the first.
    * **No code, no slot.** The markup holds to what any agent's markup does (`MishkaCmsCore.Runtime.AgentHeex`),
      and an attribute is a text, a number, yes or no, or a list, with a plain value when none is given.
    * **Checked before the card** (`refused/2`, `MishkaAutomation.Hooks.ComponentPrechecks`): the person's
      right, the name, the markup, that each attribute it reads is declared, and that it draws. So
      nobody says yes to one that then fails.
    * **Seen by nobody yet.** A component stands on no page until an edit places it, in a draft, which a
      person publishes.

  It is the site's own, never a shared one. Taking back what the answer changed on the page leaves it in the
  list of components, where a person removes it.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{AssistantMessage, Scope}
  alias MishkaAutomation.Builder.{Door, PageComponents, Pictures, Refused}
  alias MishkaAutomation.Hub.Error
  alias MishkaCmsCore.Runtime.{AgentHeex, Component, LiveViewHelpers, RuntimePreview}
  alias MishkaCmsCore.Runtime.Authoring.{CodeCheck, Inspector, Interface, Tree}
  alias MishkaCmsCore.Runtime.Authoring.Tree.Node
  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler

  @tool "components.add"
  @name ~r/\A[a-z][a-z0-9]*(-[a-z0-9]+)*\z/
  # What an attribute is when nobody gives it, so the markup can read it all the same.
  @empty %{"string" => "", "integer" => 0, "float" => 0.0, "boolean" => false, "list" => []}
  @types Map.keys(@empty)
  # What a small model calls an attribute that holds a text, whatever the tool says.
  @texts ~w(text image picture link url)
  # A grey field where a picture of the site will stand.
  @picture "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='800' height='500'%3E%3Crect width='100%25' height='100%25' fill='%23d4d4d8'/%3E%3C/svg%3E"

  @typedoc "What the call gives: `name`, `description`, `template` and `attributes`, by text keys."
  @type given :: map()

  @doc "The hub's tool that makes one."
  @spec tool() :: String.t()
  def tool, do: @tool

  @doc "The arguments of a call as they are read here, whoever made their keys."
  @spec given(map()) :: given()
  def given(%{} = arguments),
    do: Map.new(arguments, fn {key, value} -> {to_string(key), given_value(value)} end)

  defp given_value(%{} = value), do: given(value)
  defp given_value(values) when is_list(values), do: Enum.map(values, &given_value/1)
  defp given_value(value), do: value

  @doc "Why `given` cannot become a component for the person of `ctx`, or nil. Nothing is written."
  @spec refused(given(), Pictures.ctx()) :: String.t() | nil
  def refused(given, %{actor: person, site_id: site_id} = ctx) do
    component = component(given)

    with :ok <- named(component.name),
         :ok <- free(component.name, ctx),
         :ok <- no_slot(component.template),
         :ok <- AgentHeex.check(component.template),
         :ok <- no_picture(component.template),
         :ok <- not_itself(component),
         :ok <- declared(component),
         :ok <- allowed(component, person, site_id),
         {:ok, _html} <- drawn(component, site_id) do
      nil
    else
      {:error, sentence} -> sentence
    end
  end

  @doc """
  Makes the component for the answer whose run calls, and says how to place it. `shared` is the call's own
  context, which marks the write as an agent's.
  """
  @spec add(given(), map(), map()) :: {:ok, map()} | {:error, Exception.t()}
  def add(given, %{actor: person, site_id: site_id, origin: origin} = ctx, shared) do
    component = component(given)

    with %{} = answer <- AssistantMessage.on_a_page(origin[:run_id], site_id) || Door.over(),
         nil <- refused(given, ctx),
         call = PageComponents.call(unsaved(component), ctx),
         params = Map.put(component, :examples, [call]),
         {:ok, made} <-
           Scope.create(Component, :create, params, person, site_id, context: %{shared: shared}) do
      kept(answer, made)

      {:ok,
       %{
         name: made.name,
         call: call,
         note:
           "It is made and stands on no page yet. Place it with an insert of this call, with your own words and attributes."
       }}
    else
      # A sentence alone would reach the model as an unexpected error.
      "" <> sentence -> {:error, Refused.exception(sentence: sentence)}
      {:error, error} -> {:error, Refused.exception(sentence: Error.own_words(error) || unmade())}
    end
  end

  defp unsaved(component) do
    Component
    |> struct!(component)
    |> Map.merge(%{label: component.name, furnishing: nil, form_meta: nil, site_id: :own})
  end

  defp unmade, do: gettext("The component could not be made.")

  defp kept(answer, %{name: name}) do
    said =
      plain(
        "default",
        gettext_noop(
          "Made the component \"{$name}\". It stays in the list of components when the page is taken back."
        ),
        name: name
      )

    answer
    |> Ash.Changeset.for_update(:landed, %{changed: [said], parts: [%{}]},
      tenant: answer.site_id,
      authorize?: false
    )
    |> Ash.update!()
  end

  @doc """
  The document a card shows the component in: what it draws with sample words, in the site's own colours.
  `nonce` is the page's. `{:error, sentence}` when it cannot be drawn.
  """
  @spec preview(given(), String.t(), String.t() | nil) :: {:ok, String.t()} | {:error, String.t()}
  def preview(given, site_id, nonce) do
    component = component(given)

    with :ok <- AgentHeex.check(component.template),
         {:ok, html} <- drawn(component, site_id) do
      # What is drawn is read as markup once more, where a brace would be code. It stands on the white
      # paper of a page, whatever colour the editor around it has.
      {document, _note} =
        RuntimePreview.render_example(
          ~s(<div class="fixed inset-0 overflow-auto bg-white p-4" phx-no-curly-interpolation>#{html}</div>),
          PageComponents.site_name(site_id),
          nonce
        )

      {:ok, document}
    end
  end

  ## What is given

  defp component(given) do
    %{
      name: text(given["name"]),
      description: text(given["description"]),
      template: text(given["template"]),
      attrs: for(%{} = attribute <- List.wrap(given["attributes"]), do: attribute(attribute)),
      type: "general"
    }
  end

  defp attribute(given) do
    type = type(given["type"])
    values = Enum.map(List.wrap(given["choices"]), &to_string/1)

    opts =
      case {given["default"], given["needed"]} do
        {nil, true} -> %{"required" => true}
        {nil, _not_needed} -> %{"default" => if(values == [], do: @empty[type], else: hd(values))}
        {default, _either} -> %{"default" => default}
      end

    opts = if values == [], do: opts, else: Map.put(opts, "values", values)
    %{"name" => text(given["name"]), "type" => type, "opts" => helped(opts, given)}
  end

  defp type(none) when none in [nil, ""], do: "string"
  defp type(text) when text in @texts, do: "string"
  defp type(type), do: type

  defp helped(opts, %{"help" => "" <> help}) when help != "", do: Map.put(opts, "doc", help)
  defp helped(opts, _no_help), do: opts

  defp text(value) when is_binary(value), do: String.trim(value)
  defp text(_none), do: ""

  ## What is checked

  defp named(name) do
    if name =~ @name and String.length(name) in 3..60,
      do: :ok,
      else:
        {:error,
         gettext(
           "The name of a component is 3 to 60 small letters and numbers, with a - between words, such as opening-hours."
         )}
  end

  # Every one a page could mean by the name, a switched off and an archived one too.
  defp free(name, %{site_id: site_id}) do
    Component
    |> Ash.Query.for_read(:get_any, %{}, authorize?: false)
    |> Ash.Query.filter(name == ^name and (site_id == ^site_id or is_nil(site_id)))
    |> Ash.exists?(authorize?: false)
    |> case do
      false ->
        :ok

      true ->
        {:error,
         gettext(
           "There is a component \"{$name}\" already, and one that is there is never changed from here. Use it as it is, or give the new one another name.",
           name: name
         )}
    end
  end

  # Said before the rule of the markup refuses it, which cannot say what to do instead.
  defp no_slot(template) do
    if Interface.undeclared(template, [], []).slots == [],
      do: :ok,
      else:
        {:error,
         gettext(
           "A component made here has no slot: it takes its texts, its picture and its link as attributes. A person adds a slot in the component's own editor."
         )}
  end

  # A picture of the library by its id, or any address that was typed.
  defp no_picture(template) do
    typed = Pictures.unknown([%{"kind" => "insert", "template" => template}], "", fn -> "" end)

    if Pictures.ids(template) == [] and is_nil(typed),
      do: :ok,
      else:
        {:error,
         gettext(
           "A picture is an attribute of the component: read it as src=\\{@image\\}, and give the media:<id> where the component is placed."
         )}
  end

  defp not_itself(%{name: name, template: template}) do
    if name in placed(template),
      do: {:error, gettext("A component cannot stand inside itself.")},
      else: :ok
  end

  defp placed(template) do
    case Tree.parse(template) do
      {:ok, tree} ->
        for %{kind: :component} = node <- Tree.walk(tree), do: Node.component_name(node)

      {:error, _unread} ->
        []
    end
  end

  defp declared(%{template: template, attrs: attrs}) do
    case {Enum.reject(attrs, &(&1["type"] in @types)), Interface.validate(attrs, []),
          Interface.undeclared(template, attrs, [])} do
      {[%{"name" => name} | _more], _faults, _reads} ->
        {:error,
         gettext("The attribute \"{$name}\" is one of these: {$types}.",
           name: name,
           types: Enum.join(@types, ", ")
         )}

      {[], [{_kind, _index, sentence} | _more], _reads} ->
        {:error, sentence}

      {[], [], %{attrs: []}} ->
        :ok

      {[], [], %{attrs: read}} ->
        {:error,
         gettext(
           "The markup reads {$names}, which is not among its attributes.",
           names: Enum.map_join(read, ", ", &"@#{&1}")
         )}
    end
  end

  defp allowed(component, person, site_id) do
    case Scope.allowed(Component, :create, component, person, site_id) do
      :ok -> :ok
      {:error, error} -> {:error, Error.own_words(error) || unmade()}
    end
  end

  ## What it draws

  # Only markup that held to the agent's rule is drawn: drawing runs its expressions.
  defp drawn(%{template: template} = component, site_id) do
    site_id
    |> PageComponents.site_name()
    |> LiveViewHelpers.rendering_for(fn ->
      LiveViewCompiler.draw_template(template, samples(component, site_id))
    end)
    |> case do
      {:ok, html} -> {:ok, html}
      {:error, failure} -> {:error, undrawn(CodeCheck.drawing_fault(failure))}
    end
  end

  defp undrawn(nil),
    do:
      gettext(
        "The component cannot be drawn with the attributes it has. Look at what its markup reads."
      )

  defp undrawn(fault),
    do: gettext("The markup cannot be drawn: {$why}", why: CodeCheck.message(fault))

  # An attribute the markup does not read has nothing to draw.
  defp samples(%{template: template, attrs: attrs}, site_id) do
    %{attrs: read} = Interface.undeclared(template, [], [])

    attrs
    |> Enum.filter(&(&1["name"] in read))
    |> Map.new(&{key(&1), sample(&1)})
    |> Map.merge(%{site: PageComponents.site_name(site_id), component_name: nil})
  end

  # sobelow_skip ["DOS.StringToAtom"]
  # Only a name the markup reads, which the check of the markup made an atom of when it parsed it. It held to the
  # rule of an identifier before, and a call gives at most a few.
  defp key(%{"name" => name}), do: String.to_atom(name)

  # What is empty or off by default is drawn filled and on, so nothing of the markup stays unseen.
  defp sample(%{"opts" => %{"default" => default}}) when default not in ["", 0, 0.0, false],
    do: default

  defp sample(%{"opts" => %{"values" => [first | _more]}}), do: first
  defp sample(%{"type" => "integer"}), do: 3
  defp sample(%{"type" => "float"}), do: 3.0
  defp sample(%{"type" => "boolean"}), do: true
  defp sample(%{"type" => "list"}), do: []

  defp sample(%{"name" => name}) do
    cond do
      name =~ ~r/(^|_)(src|image|picture|photo|logo|poster)$/ -> @picture
      name =~ ~r/(^|_)(href|url|link|address)$/ -> "#"
      name =~ ~r/(^|_)(class|id)$/ -> ""
      true -> Inspector.label(name)
    end
  end
end
