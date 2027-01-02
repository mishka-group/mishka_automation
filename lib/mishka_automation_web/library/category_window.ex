# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.CategoryWindow do
  @moduledoc """
  "Manage categories" of the Library's Skills (#435), for who may write skills: every category in its
  order, each with how many skills it holds and where it comes from. They move up and down, are hidden
  and shown, and one the reader's site added is renamed or deleted: an empty one after a question, one
  with skills with a pick of where they go (`MishkaAutomation.Library.CategoryMoveForm`). Under them,
  a new one is added.

  It manages the list of the site the reader is on, and for a master on All sites the one for every
  site. Its rows are the Library's own read (`MishkaAutomation.Skills.library/2`), so it follows what
  others change. The page hands it the events that start with `category_` (`handle/3`) and what its
  forms tell (`told/2`), and reads its skills again after each.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Library.CategoryMoveForm
  alias MishkaAutomation.{Scope, SkillCategory, SkillCategoryOrder}
  alias MishkaAutomation.Skills.Categories
  alias MishkaAutomationWeb.{Components, Helpers, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.{Errors, Toast}
  alias Phoenix.LiveView.JS

  @window "library-categories-window"
  @button "mk-b2 flex size-[30px] flex-none cursor-pointer items-center justify-center rounded-lg border border-[#e3e2dd] bg-white text-[#3a382f] max-[640px]:size-11"
  @small "mk-b2 inline-flex h-[30px] flex-none cursor-pointer items-center rounded-lg border border-[#e3e2dd] bg-white px-2.5 text-[11.5px] font-bold text-[#3a382f] max-[640px]:h-11"

  @doc "The state of the window on a page: what is open in it (`category_open`) and what it said last."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket), do: assign(socket, category_open: nil, category_said: nil)

  attr(:categories, :list, required: true, doc: "each with its `count`")
  attr(:open, :any, required: true, doc: "`{:rename | :move, value}` of the row that is open")
  attr(:said, :string, default: nil)
  attr(:site_id, :string, default: nil)
  attr(:round, :integer, required: true)
  attr(:current_user, :map, required: true)

  def window(assigns) do
    assigns =
      assign(assigns,
        id: @window,
        button: @button,
        small: @small,
        last: length(assigns.categories) - 1,
        most: Categories.limits().most
      )

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="folder"
      title={gettext("Manage categories")}
      sub={
        if @site_id,
          do: gettext("What the skills of this site are sorted by. Everyone of the site sees it."),
          else:
            gettext(
              "For every site. A site that arranged its own list keeps its order. What one site added shows when you pick that site."
            )
      }
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <p class="sr-only" aria-live="polite" data-testid="library-category-said">{@said}</p>
      <ul class="m-0 flex list-none flex-col gap-2 p-0" aria-label={gettext("Categories")}>
        <li
          :for={{category, at} <- Enum.with_index(@categories)}
          id={"category-row-#{dom(category.value)}"}
          class="rounded-[12px] border border-[#ecebe6] bg-white p-2.5"
          data-testid="library-category"
          data-category={category.value}
        >
          <div class="flex flex-wrap items-center gap-2">
            <div class="min-w-[140px] flex-1">
              <div class={[
                "text-[13px] font-bold [overflow-wrap:anywhere]",
                if(category.hidden?, do: "text-[#6f6d68]", else: "text-[#17161a]")
              ]}>
                {category.name}
              </div>
              <div class="text-[11px] font-medium text-[#6f6d68]">{about(category, @site_id)}</div>
            </div>
            <div class="flex flex-none items-center gap-1.5">
              <button
                :for={{way, label, off?} <- ways(category, at, @last)}
                type="button"
                id={"category-#{way}-#{dom(category.value)}"}
                phx-click="category_place"
                phx-value-category={category.value}
                phx-value-way={way}
                aria-disabled={to_string(off?)}
                title={label}
                class={[@button, off? && "opacity-40"]}
                data-testid={"library-category-#{way}"}
              >
                <Components.glyph name="chevd" size={14} class={way == "up" && "rotate-180"} />
                <span class="sr-only">{label}</span>
              </button>
              <button
                type="button"
                phx-click="category_hide"
                phx-value-category={category.value}
                phx-value-hide={to_string(not category.hidden?)}
                class={@small}
                data-testid="library-category-hide"
              >
                {if category.hidden?, do: gettext("Show"), else: gettext("Hide")}
                <span class="sr-only">{category.name}</span>
              </button>
              <button
                :if={own?(category, @site_id)}
                type="button"
                phx-click="category_open"
                phx-value-category={category.value}
                phx-value-what="rename"
                title={gettext("Rename {$name}", name: category.name)}
                class={@button}
                data-testid="library-category-rename"
              >
                <Components.glyph name="edit" size={14} />
                <span class="sr-only">{gettext("Rename {$name}", name: category.name)}</span>
              </button>
              <button
                :if={own?(category, @site_id)}
                type="button"
                phx-click="category_open"
                phx-value-category={category.value}
                phx-value-what="delete"
                title={gettext("Delete {$name}", name: category.name)}
                class={[@button, "!border-[#f0dcd8] !bg-[#fdf3f1] !text-[#c0473d]"]}
                data-testid="library-category-delete"
              >
                <Components.glyph name="trash" size={14} />
                <span class="sr-only">{gettext("Delete {$name}", name: category.name)}</span>
              </button>
            </div>
          </div>
          <div
            :if={@open == {:rename, category.value}}
            class={["mt-3", inline()]}
            data-testid="library-category-rename-form"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={"skill-category-#{category.id}-#{@round}"}
              resource={SkillCategory}
              current_user={@current_user}
              record_id={category.id}
              notify_dirty
            />
          </div>
          <div
            :if={@open == {:move, category.value}}
            class={["mt-3", inline()]}
            data-testid="library-category-move-form"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={"skill-category-move-#{category.id}-#{@round}"}
              resource={CategoryMoveForm}
              current_user={@current_user}
              defaults={%{category: category.id}}
              notify_dirty
            />
          </div>
        </li>
      </ul>
      <section class="mt-4 rounded-[14px] border border-[#ecebe6] bg-[#faf9f6] p-3.5">
        <h3 class="mt-0 mb-2 text-[12.5px] font-bold text-[#17161a]">{gettext("Add a category")}</h3>
        <p
          :if={room(@categories, @site_id) >= @most}
          class="m-0 text-xs font-medium text-[#6f6d68]"
          data-testid="library-category-full"
        >
          {gettext("{$most} are added, which is the most. Delete one to add another.", most: @most)}
        </p>
        <div :if={room(@categories, @site_id) < @most} class={inline()}>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"skill-category-new-#{@round}"}
            resource={SkillCategory}
            current_user={@current_user}
            notify_dirty
          />
        </div>
      </section>
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext("A category changes nothing about who may use a skill.")}
        </span>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          data-testid="library-categories-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  # A gervaz form between the rows: its submit row stands in the flow, not along the window's foot.
  defp inline,
    do:
      "[&_[data-role=gervaz-form-submit]]:!static [&_[data-role=gervaz-form-submit]]:!mx-0 [&_[data-role=gervaz-form-submit]]:!mt-3 [&_[data-role=gervaz-form-submit]]:!border-0 [&_[data-role=gervaz-form-submit]]:!bg-transparent [&_[data-role=gervaz-form-submit]]:!p-0 [&_[data-role=gervaz-form-submit]]:after:!hidden"

  defp dom(value), do: Base.url_encode64(value, padding: false)

  defp own?(%{kind: :own, site_id: whose}, site_id), do: whose == site_id
  defp own?(_category, _site_id), do: false

  defp room(categories, site_id), do: Enum.count(categories, &own?(&1, site_id))

  defp ways(%{name: name}, at, last) do
    [
      {"up", gettext("Move {$name} up", name: name), at == 0},
      {"down", gettext("Move {$name} down", name: name), at == last}
    ]
  end

  defp about(category, site_id) do
    [skills(category.count), from(category, site_id), category.hidden? && gettext("hidden")]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" · ")
  end

  defp skills(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 skill}}\n* {{{$count} skills}}",
        count: count
      )

  defp from(%{kind: :shipped}, _site_id), do: gettext("comes with Automation")
  defp from(%{kind: :plugin}, _site_id), do: gettext("from a plugin")

  defp from(%{site_id: nil}, site_id) when is_binary(site_id),
    do: gettext("for every site, kept by a master")

  defp from(_own, _site_id), do: nil

  ## What the person presses

  @doc "Answers the page's event `category_*`; a category that is gone meanwhile answers nothing."
  @spec handle(String.t(), map(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def handle("category_manage", _params, socket) do
    socket
    |> attach()
    |> Windows.open(@window)
  end

  def handle(event, %{"category" => value} = params, socket) do
    case Enum.find(socket.assigns.skills.categories, &(&1.value == value)) do
      nil -> socket
      category -> pressed(event, category, params, socket)
    end
  end

  def handle(_event, _params, socket), do: socket

  defp pressed("category_place", category, %{"way" => way}, socket) when way in ~w(up down) do
    all = socket.assigns.skills.categories
    from = Enum.find_index(all, &(&1.value == category.value))
    to = if way == "up", do: max(from - 1, 0), else: min(from + 1, length(all) - 1)
    moved = Enum.slide(all, from, to)
    target = "category-#{way}-#{dom(category.value)}"

    said =
      gettext("{$name} is number {$at} of {$all}.",
        name: category.name,
        at: to + 1,
        all: length(all)
      )

    case from == to do
      true ->
        socket

      false ->
        socket
        |> save(%{places: Enum.map(moved, & &1.value)}, moved, said)
        |> Helpers.exec_js(target, JS.focus(to: "##{target}"))
    end
  end

  defp pressed("category_hide", category, %{"hide" => hide}, socket) do
    hide? = hide == "true"

    now =
      Enum.map(
        socket.assigns.skills.categories,
        &if(&1.value == category.value, do: %{&1 | hidden?: hide?}, else: &1)
      )

    hidden = for entry <- now, entry.hidden?, do: entry.value

    said =
      if hide?,
        do: gettext("{$name} is hidden. Its skills stay in it.", name: category.name),
        else: gettext("{$name} is shown.", name: category.name)

    save(socket, %{hidden: hidden}, now, said)
  end

  defp pressed("category_open", category, %{"what" => what}, socket) do
    case {own?(category, socket.assigns.site_id), what, category.count} do
      {true, "rename", _count} -> assign(socket, :category_open, {:rename, category.value})
      {true, "delete", 0} -> ask(socket, category)
      {true, "delete", _skills} -> assign(socket, :category_open, {:move, category.value})
      _not_theirs -> socket
    end
  end

  defp pressed("category_delete", %{id: id}, _params, socket) do
    user = socket.assigns.current_user

    with {:ok, category} <- Ash.get(SkillCategory, id, actor: user, tenant: user.site_id),
         :ok <- Scope.destroy(category, :destroy, user) do
      Toast.push(socket, :ok, gettext("{$name} is deleted.", name: category.name))
    else
      {:error, error} -> refused(socket, error)
    end
  end

  defp pressed(_event, _category, _params, socket), do: socket

  defp ask(socket, category) do
    Ask.ask(
      socket,
      [
        title: gettext("Delete {$name}?", name: category.name),
        body: gettext("No skill is in it. This cannot be taken back."),
        tone: :danger,
        confirm_label: gettext("Delete it")
      ],
      category,
      "category_delete",
      %{"category" => category.value}
    )
  end

  # The list is drawn as it will be at once; the page's own read follows with what was kept.
  defp save(socket, params, categories, said) do
    %{current_user: user, site_id: site_id, skills: skills} = socket.assigns
    opts = [upsert_fields: Map.keys(params) ++ [:updated_at]]

    case Scope.create(SkillCategoryOrder, :save, params, user, site_id, opts) do
      {:ok, _order} ->
        assign(socket, skills: %{skills | categories: categories}, category_said: said)

      {:error, error} ->
        refused(socket, error)
    end
  end

  defp refused(socket, error),
    do: Toast.push(socket, :error, Errors.extract_error_message(error, SkillCategory), ms: 6000)

  @doc "What one of its forms told the page: nil for a message that is not its own."
  @spec told(term(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t() | nil
  def told({:form_saved, :create, %SkillCategory{name: name}}, socket),
    do: done(socket, gettext("{$name} is added.", name: name))

  def told({:form_saved, :update, %SkillCategory{name: name}}, socket),
    do: done(socket, gettext("It is called {$name} now.", name: name))

  def told({:form_saved, :create, %CategoryMoveForm{}}, socket),
    do: done(socket, gettext("Its skills moved and the category is deleted."))

  def told({:form_cancelled, form}, socket) when form in [SkillCategory, CategoryMoveForm],
    do: assign(socket, :category_open, nil)

  def told(_message, _socket), do: nil

  # A new round empties the form that adds one.
  defp done(socket, said) do
    socket
    |> assign(category_open: nil, category_said: said)
    |> update(:round, &(&1 + 1))
    |> Toast.push(:ok, said)
  end
end
