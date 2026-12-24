# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Packs do
  @moduledoc """
  "Check packs" on Checks and learning (#337, design board Checks): a card for each pack of the site,
  a plugin's first, with its checks, which of them are on in the profile looked at, and its last gates.
  A pack and a check open a drawer; a pack is switched off there with a reason, and on again. "New
  check" and "New pack", the page's head buttons, are its windows.

  A section of the page (`MishkaAutomationWeb.Checks.Section`). It reads one parameter of the address:
  `profile` (`light`, `standard`, `strict`; `standard` for any other word), which only changes what is
  shown: a step picks its own in the builder. Packs are one site's, so on All sites it asks for one.

  It reads off the paint: the packs, how many workflows use each and their newest gates
  (`MishkaAutomation.Evals.Packs`, `MishkaAutomation.Evals.PackGates`), three queries whatever their
  number, again when a pack changes or a run moved, at most once every two seconds.

  ## Test ids

  `checks-packs`, `checks-packs-profile-<name>`, each `checks-pack` (`data-key`, `data-off`) with
  `checks-pack-check`, `checks-pack-place`, `checks-pack-gates` and `checks-pack-rate`; `checks-packs-loading`,
  `checks-packs-error`, `checks-packs-all-sites`; the drawer's `checks-pack-off`, `checks-pack-on`,
  `checks-pack-remove`, `checks-pack-add`, `checks-check-remove`, `checks-check-findings`; the windows'
  `checks-new-check-save` and `checks-new-pack-save`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CheckPack, Scope, Topics}
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Evals.{PackGates, Packs, Profile}
  alias MishkaAutomation.Evals.Page.{PackCheckForm, PackForm}
  alias MishkaAutomationWeb.Checks.{FormWindow, PackDrawer, Section, Words}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaGervaz.Toast

  @drawer "checks-packs-drawer"
  @window "checks-packs-window"

  @doc "What it hears beside the page's own topics: a pack that changed."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: ["automation:check_pack:#{site_id}:changed"]

  @doc "Whether the reader of `context` may make a pack, so its head buttons are drawn."
  @spec may_make?(map()) :: boolean()
  def may_make?(%{actor: actor, site_id: site_id}),
    do: Scope.may?(CheckPack, :make, actor, site_id)

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       packs: nil,
       used: %{},
       gates: %{},
       place?: false,
       failed?: false,
       refresh_due: nil,
       drawer: nil,
       week: nil,
       window: nil,
       round: 0
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, context: context, profile: profile(context.params["profile"]))
      |> assign(may?: may_make?(context))
      |> first()

    {:ok, new_socket}
  end

  defp profile(name), do: Enum.find(Profile.names(), :standard, &(to_string(&1) == name))

  defp first(%{assigns: %{context: %{site_id: nil}}} = socket), do: socket

  defp first(socket), do: Section.first(socket, &read/1)

  defp read(%{assigns: %{context: %{site_id: site_id}}}) do
    fn ->
      packs = Packs.all(site_id)
      keys = Enum.map(packs, & &1.key)

      %{
        packs: packs,
        used: Packs.used(keys, site_id),
        gates: PackGates.last(keys, site_id),
        place?: Checks.place(site_id) != nil
      }
    end
  end

  ## What it hears

  defp heard(
         %{assigns: %{context: %{site_id: nil}}} = socket,
         {:head, "automation.checks." <> _, _}
       ) do
    Toast.send_toast(:info, gettext("Packs are one site's. Pick a site at the top first."))
    socket
  end

  defp heard(%{assigns: %{context: %{site_id: nil}}} = socket, _message), do: socket
  defp heard(socket, {:moved, :all}), do: Refresh.refresh(socket, &read/1, now: true)

  defp heard(%{assigns: %{context: %{site_id: site_id}}} = socket, {:moved, topics}) do
    cond do
      Section.moved?(topics, topics(site_id)) -> Refresh.refresh(socket, &read/1, now: true)
      Section.moved?(topics, Topics.checks(site_id)) -> Refresh.refresh(socket, &read/1)
      true -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(socket, {:head, "automation.checks.new_check", _params}),
    do: opened(socket, {:check, "content"})

  defp heard(socket, {:head, "automation.checks.new_pack", _params}), do: opened(socket, :pack)

  defp heard(socket, {:form_saved, :create, %PackCheckForm{kept: %{pack: pack}}}) do
    Section.window(:close, @window)

    Toast.send_toast(
      :ok,
      gettext(
        "The check joined the pack \"{$pack}\". Steps that use it have it from the next run.",
        pack: name(socket, pack)
      )
    )

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp heard(socket, {:form_saved, :create, %PackForm{name: name}}) do
    Section.window(:close, @window)

    Toast.send_toast(
      :ok,
      gettext("The pack \"{$pack}\" is ready. Pick it on a step in the builder.", pack: name),
      navigate: Routes.workflows_path(),
      link_label: gettext("Workflows")
    )

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp heard(socket, {:answer, "pack_off", %{"key" => key, "reason" => reason}}),
    do: changed(socket, key, &Scope.update(&1, :switch_off, %{reason: reason}, &2), :off)

  defp heard(socket, {:answer, "pack_remove", %{"key" => key}}),
    do: changed(socket, key, &gone/2, :removed)

  defp heard(socket, {:answer, "check_remove", %{"key" => key, "id" => id}}),
    do:
      changed(socket, key, &Scope.update(&1, :remove_check, %{check_id: id}, &2), :check_removed)

  defp heard(socket, {:toast_undo, {:check_pack_on, key}}), do: switch_on(socket, key)
  defp heard(socket, _message), do: socket

  defp gone(row, actor) do
    case Scope.destroy(row, :destroy, actor) do
      :ok -> {:ok, row}
      {:error, error} -> {:error, error}
    end
  end

  defp switch_on(socket, key),
    do: changed(socket, key, &Scope.update(&1, :switch_on, %{}, &2), :on)

  defp changed(%{assigns: %{context: %{actor: actor}}} = socket, key, change, done) do
    pack = pack(socket, key)

    with {:ok, row} <- Packs.row(key, actor), {:ok, _changed} <- change.(row, actor) do
      said(done, (pack && pack.name) || "", key)
      if done == :removed, do: Section.window(:close, @drawer)
    else
      {:error, error} -> Toast.send_toast(:error, FormWindow.sentence(error))
    end

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp said(:off, name, key),
    do:
      Toast.send_toast(:warn, gettext("The pack \"{$pack}\" is off.", pack: name),
        undo: {:check_pack_on, key}
      )

  defp said(:on, name, _key),
    do: Toast.send_toast(:ok, gettext("The pack \"{$pack}\" is on again.", pack: name))

  defp said(:removed, name, _key),
    do: Toast.send_toast(:ok, gettext("The pack \"{$pack}\" was removed.", pack: name))

  defp said(:check_removed, name, _key),
    do: Toast.send_toast(:ok, gettext("The check left the pack \"{$pack}\".", pack: name))

  defp pack(%{assigns: %{packs: packs}}, key), do: Enum.find(packs || [], &(&1.key == key))

  defp name(socket, %{key: key, name: own}) do
    case pack(socket, key) do
      nil -> own
      pack -> pack.name
    end
  end

  defp opened(%{assigns: %{may?: false}} = socket, _window) do
    Toast.send_toast(:info, gettext("Only an admin of Automation changes the packs."))
    socket
  end

  defp opened(socket, window) do
    Section.window(:open, @window)
    socket |> assign(:window, window) |> update(:round, &(&1 + 1))
  end

  ## What is pressed

  @impl true
  def handle_event("retry", _params, socket) do
    new_socket = socket |> assign(failed?: false) |> Refresh.refresh(&read/1, now: true)
    {:noreply, new_socket}
  end

  def handle_event("pack", %{"key" => key}, socket) do
    Section.drawer(@drawer)
    {:noreply, assign(socket, drawer: {:pack, key})}
  end

  def handle_event("check", %{"key" => key, "id" => id}, socket) do
    Section.drawer(@drawer)
    {:noreply, socket |> assign(drawer: {:check, key, id}, week: nil) |> week(key, id)}
  end

  def handle_event("on", %{"key" => key}, socket), do: {:noreply, switch_on(socket, key)}

  def handle_event("off", %{"key" => key}, socket),
    do: {:noreply, ask(socket, key, &PackDrawer.off/1, "pack_off")}

  def handle_event("remove", %{"key" => key}, socket),
    do: {:noreply, ask(socket, key, &PackDrawer.remove/1, "pack_remove")}

  def handle_event("check_remove", %{"key" => key, "id" => id}, socket),
    do: {:noreply, ask(socket, key, &PackDrawer.take_out/1, "check_remove", %{"id" => id})}

  def handle_event("add", %{"key" => key}, socket) do
    Section.window(:close, @drawer)
    {:noreply, opened(socket, {:check, key})}
  end

  # The findings of one check, in the section beside this one.
  def handle_event("findings", %{"name" => name}, socket) do
    Section.window(:close, @drawer)
    {:noreply, Section.go(socket, %{"findings" => "all", "check" => name})}
  end

  defp ask(socket, key, confirm, event, more \\ %{}) do
    case pack(socket, key) do
      nil -> socket
      pack -> Section.ask(socket, confirm.(pack), event, Map.put(more, "key", key))
    end
  end

  defp week(%{assigns: %{context: %{site_id: site_id}}} = socket, key, id) do
    with %{checks: checks} <- pack(socket, key),
         %{name: name} <- Enum.find(checks, &(&1.id == id)) do
      MishkaGervaz.Messages.start_async(socket, :week, fn ->
        {id, PackGates.week(key, name, site_id)}
      end)
    else
      _gone -> socket
    end
  end

  @impl true
  def handle_async(:refresh, {:ok, read}, socket),
    do: {:noreply, socket |> assign(read) |> assign(failed?: false) |> Refresh.refreshed(&read/1)}

  def handle_async(:refresh, {:exit, _reason}, socket) do
    new_socket =
      socket |> assign(failed?: is_nil(socket.assigns.packs)) |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  def handle_async(:week, {:ok, {id, numbers}}, socket) do
    case socket.assigns.drawer do
      {:check, _key, ^id} -> {:noreply, assign(socket, :week, numbers)}
      _another -> {:noreply, socket}
    end
  end

  def handle_async(:week, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :week, :failed)}

  ## What it shows

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <section id="packs" class="flex scroll-mt-20 flex-col gap-3.5" data-testid="checks-packs">
        <Section.head title={gettext("Check packs")}>
          <:sub>{Words.profile_text(@profile)}</:sub>
          <div class="flex flex-wrap items-center gap-x-3 gap-y-2">
            <.link
              navigate={Routes.settings_path("plugins")}
              class="text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
            >
              {gettext("Plugins that bring packs")}
            </.link>
            <Components.segmented
              label={gettext("Show which checks are on in this profile")}
              value={to_string(@profile)}
              options={
                for name <- Profile.names(),
                    do: %{
                      value: to_string(name),
                      label: Profile.label(name),
                      patch: Section.path(@context, %{"profile" => to_string(name)})
                    }
              }
              testid="checks-packs-profile"
            />
          </div>
        </Section.head>

        <Section.card :if={@context.site_id == nil} data-testid="checks-packs-all-sites">
          <p class="m-0 text-[13px] font-medium text-[#5c5a54]">
            {gettext("Packs are one site's. Pick a site at the top to see and change its packs.")}
          </p>
        </Section.card>
        <Section.failed
          :if={@failed?}
          title={gettext("The packs could not be read")}
          target={@myself}
          testid="checks-packs-error"
        />
        <div
          :if={@context.site_id != nil and !@failed?}
          class="grid grid-cols-3 items-start gap-3.5 max-[1100px]:grid-cols-2 max-[640px]:grid-cols-1"
          aria-busy={is_nil(@packs) && "true"}
        >
          <Section.card
            :for={_ <- 1..2}
            :if={is_nil(@packs)}
            class="mk-late flex flex-col gap-2"
            data-testid="checks-packs-loading"
          >
            <span class="mk-skel h-10 rounded-xl"></span>
            <span :for={_ <- 1..4} class="mk-skel h-6 rounded-lg"></span>
          </Section.card>
          <.pack
            :for={pack <- @packs || []}
            pack={pack}
            profile={@profile}
            gates={@gates[pack.key]}
            place?={@place?}
            myself={@myself}
          />
        </div>
      </section>

      <PackDrawer.drawer
        id="checks-packs-drawer"
        open={@drawer}
        packs={@packs || []}
        used={@used}
        gates={@gates}
        week={@week}
        profile={@profile}
        may?={@may?}
        myself={@myself}
      />
      <FormWindow.window
        :if={@window}
        id="checks-packs-window"
        form={"checks-packs-form-#{@round}"}
        user={@context.actor}
        {window(@window, @packs || [])}
      />
    </div>
    """
  end

  defp window({:check, key}, packs),
    do: [
      resource: PackCheckForm,
      icon: "shield",
      title: gettext("New check"),
      sub: gettext("It joins a pack. Steps that use the pack get it at once."),
      width: "sm:w-[min(760px,calc(100vw-48px))]",
      note:
        gettext("What it finds on a record that is there already is known, and blocks nothing."),
      submit: gettext("Add the check"),
      save: "checks-new-check-save",
      defaults: %{packs: Enum.map(packs, &{&1.name, &1.key}), pack: key}
    ]

  defp window(:pack, _packs),
    do: [
      resource: PackForm,
      icon: "layers",
      title: gettext("New pack"),
      sub: gettext("A set of checks that steps can use together."),
      width: "sm:w-[min(720px,calc(100vw-48px))]",
      note: gettext("A plugin can bring a pack too. This form makes one by hand, for this site."),
      submit: gettext("Create the pack"),
      save: "checks-new-pack-save",
      defaults: %{}
    ]

  attr(:pack, :map, required: true)
  attr(:profile, :atom, required: true)
  attr(:gates, :map, default: nil)
  attr(:place?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp pack(assigns) do
    %{pack: pack, profile: profile, gates: read} = assigns
    off? = pack.off != nil

    assigns =
      assign(assigns,
        off?: off?,
        on: if(off?, do: 0, else: Enum.count(pack.checks, &Packs.on?(&1, profile))),
        gates: (read && read.gates) || [],
        unsteady: (read && read.unsteady) || MapSet.new()
      )

    ~H"""
    <Section.card
      class={["p-4.5!", @off? && "opacity-60"]}
      data-testid="checks-pack"
      data-key={@pack.key}
      data-off={to_string(@off?)}
    >
      <button
        type="button"
        phx-click="pack"
        phx-value-key={@pack.key}
        phx-target={@myself}
        title={gettext("Open this pack")}
        class="mk-row flex w-full cursor-pointer items-center gap-[11px] rounded-xl border-0 bg-transparent p-0.5 text-left font-[inherit] text-[#1b1a18]"
      >
        <span class="flex size-10 flex-none items-center justify-center rounded-xl bg-[#eeedfb] text-[#4f4bcc]">
          <Components.glyph name={@pack.icon} size={19} />
        </span>
        <span class="min-w-0 flex-auto">
          <span class={["block text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {@pack.name}
          </span>
          <span class={["block truncate text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
            {PackDrawer.source(@pack)}
          </span>
        </span>
        <Components.chip>
          {if @off?,
            do: gettext("Off"),
            else: gettext("{$on} of {$count} on", on: @on, count: length(@pack.checks))}
        </Components.chip>
      </button>
      <p
        :if={Packs.of_code?(@pack)}
        class="m-0 mt-2.5 px-2 text-xs font-medium text-[#5c5a54]"
        data-testid="checks-pack-place"
      >
        {if @place?,
          do: gettext("Checks the code of a Coding agent step, on the server runner."),
          else: gettext("Needs a place to run code: a server runner.")}
        <.link navigate={Routes.agents_path()} class="font-bold text-[#4f4bcc]">
          {if @place?, do: gettext("Coding agents"), else: gettext("Pair one")}
        </.link>
      </p>
      <div class="mt-3 flex flex-col gap-[5px]">
        <.check
          :for={check <- @pack.checks}
          check={check}
          key={@pack.key}
          on?={!@off? and Packs.on?(check, @profile)}
          unsteady?={MapSet.member?(@unsteady, check.name)}
          myself={@myself}
        />
        <p :if={@pack.checks == []} class="m-0 px-2 text-xs font-medium text-[#6f6d68]">
          {gettext("It has no check yet.")}
        </p>
      </div>
      <div class="mt-3 border-t border-[#f0efea] pt-3">
        <div class="flex items-center justify-between gap-2">
          <span class="text-[10.5px] font-bold text-[#6f6d68]">
            {gettext("Last {$count} gates", count: PackGates.most())}
          </span>
          <span
            class={["text-[10.5px] text-[#6f6d68]", Components.mono_font()]}
            data-testid="checks-pack-rate"
          >
            {Words.gates(@gates)}
          </span>
        </div>
        <div class="mt-1.5 flex h-4 gap-0.5" aria-hidden="true" data-testid="checks-pack-gates">
          <span
            :for={gate <- padded(@gates)}
            class={["min-w-0 flex-1 rounded-[2px]", bar(gate)]}
            data-gate={gate}
          ></span>
        </div>
      </div>
    </Section.card>
    """
  end

  defp padded(gates), do: List.duplicate(nil, PackGates.most() - length(gates)) ++ gates

  defp bar(:pass), do: "bg-[#1f9d6b]"
  defp bar(:fail), do: "bg-[#c8546d]"
  defp bar(:unknown), do: "bg-[#e0a23a]"
  defp bar(nil), do: "bg-[#f0efea]"

  attr(:check, :map, required: true)
  attr(:key, :string, required: true)
  attr(:on?, :boolean, required: true)
  attr(:unsteady?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp check(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="check"
      phx-value-key={@key}
      phx-value-id={@check.id}
      phx-target={@myself}
      class={[
        "mk-row grid w-full cursor-pointer grid-cols-[8px_minmax(0,1fr)_auto_48px] items-center gap-2 rounded-[9px] border-0 px-[9px] py-1.5 text-left font-[inherit] max-[640px]:min-h-11",
        (@on? && "bg-[#faf9f6]") || "bg-transparent"
      ]}
      data-testid="checks-pack-check"
      data-check={@check.check}
      data-on={to_string(@on?)}
    >
      <span class={["size-2 rounded-full", (@on? && "bg-[#1f9d6b]") || "bg-[#e4e2dc]"]}></span>
      <span class={[
        "truncate text-xs font-semibold",
        (@on? && "text-[#17161a]") || "text-[#6f6d68]"
      ]}>
        {@check.name || @check.check}
        <span :if={@unsteady?} class="font-bold text-[#8a5a00]" data-testid="checks-pack-unsteady">
          · {gettext("unsteady")}
        </span>
      </span>
      <span class={["rounded-full px-2 py-0.5 text-[10.5px] font-bold", Words.kind_class(@check.kind)]}>
        {Words.kind(@check.kind)}
      </span>
      <span class={["text-right text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
        {cond do
          !@check.there? -> gettext("gone")
          @on? -> Words.cost(@check.cost)
          true -> gettext("off")
        end}
      </span>
    </button>
    """
  end
end
