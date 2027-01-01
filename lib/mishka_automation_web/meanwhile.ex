# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Meanwhile do
  @moduledoc """
  Says in a gervaz form that somebody else saved the record while it was open, as the form's
  `on_error` hook:

    * what the other person changed and this one did not is taken in;
    * a field both changed keeps what was typed here, with the other's value under it;
    * a line by the Save button says what happened. Saving again keeps what is in the form.

  A form that makes a record where there is one already (`MishkaAutomation.Meanwhile.ask/2`) says
  what is there, and writes over it only when it is saved again.

  Nothing typed is lost, and nothing is written until the second press. A save refused for another
  reason is left as gervaz words it. The refusal itself is `MishkaAutomation.Meanwhile`'s for a form
  that is a resource of its own, and `MishkaAutomation.Resources.Changes.StillAsOpened`'s for a form
  of the record.

  A page that hears the saves of the record its form holds says so at once, before the Save:
  `saved_by/3` tells a save of somebody else, `saved_words/2` words it and `saved_notice/1` draws it
  over a form with unsaved words. A form nobody typed in follows the save in silence.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Query.NotFound
  alias MishkaAutomation.Meanwhile
  alias MishkaAutomationWeb.People.Page, as: People
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Form.Web.DataLoader.RecordLoader
  alias MishkaGervaz.Form.Web.Events.RelationHandler
  alias MishkaGervaz.Form.Web.State
  alias MishkaGervaz.Helpers

  @doc "A form's `on_error` hook: the state to show after a refused save."
  @spec on_error(Phoenix.HTML.Form.t(), State.t()) :: State.t()
  def on_error(%{source: source} = form, state) do
    errors = AshPhoenix.Form.raw_errors(source)

    case Enum.find(errors, &(Meanwhile.now(&1) != :error)) do
      nil ->
        state

      error ->
        case Meanwhile.now(error) do
          {:ok, :stale} ->
            source |> stale(state) |> keys_too(source, Meanwhile.keys(error))

          {:ok, {:ask, sentence, values}} ->
            asked(form, sentence, values, state)

          {:ok, now} ->
            who = Meanwhile.who(error)
            merged(form, form, now, &Map.get(who, &1, :nobody), state, &posted/2)
        end
    end
  end

  @doc """
  Who saved the record `id` with one of `actions`, from what a page heard: `{:ok, person}` (nil for
  nobody known), or `:none` for another message and for a save of the page's own form.
  """
  @spec saved_by(term(), String.t(), [atom()]) :: {:ok, map() | nil} | :none
  def saved_by(%Phoenix.Socket.Broadcast{payload: saved}, id, actions),
    do: saved_by(saved, id, actions)

  def saved_by(
        %Ash.Notifier.Notification{action: %{name: name}, data: %{id: id}, from: from} = saved,
        id,
        actions
      )
      when from != self(),
      do: if(name in actions, do: {:ok, saved.actor}, else: :none)

  def saved_by(_another, _id, _actions), do: :none

  @doc "What a form with unsaved words says to `reader` once `person` saved the record."
  @spec saved_words(map() | nil, map()) :: String.t()
  def saved_words(%{id: id}, %{id: id}),
    do:
      gettext(
        "You saved this in another tab while it was open here. What you typed is kept, and what you did not touch takes the saved values when you save. If you changed the same thing in both, saving asks before it writes over it."
      )

  def saved_words(person, reader) do
    gettext(
      "{$name} saved this while you had it open. What you typed is kept, and what you did not touch takes their values when you save. If you both changed the same thing, saving asks before it writes over theirs.",
      name: name(person, reader)
    )
  end

  defp name(%{email: _email} = person, reader), do: People.name(person, reader)
  defp name(_nobody, _reader), do: gettext("Somebody")

  attr(:said, :string, default: nil, doc: "`saved_words/2`, or nil for nothing to say.")
  attr(:testid, :string, required: true)
  attr(:class, :any, default: nil)

  @doc "The line over a form that says who saved the record while it holds unsaved words."
  def saved_notice(assigns) do
    ~H"""
    <p
      :if={@said}
      role="status"
      class={[
        "m-0 rounded-[11px] bg-[#fdf3dc] px-3.5 py-2.5 text-[12.5px] font-medium text-[#8a5a00]",
        @class
      ]}
      data-testid={@testid}
    >
      {@said}
    </p>
    """
  end

  @doc "Whether a refused save of `form` was refused since somebody else saved meanwhile."
  @spec crossed?(Phoenix.HTML.Form.t()) :: boolean()
  def crossed?(%{source: source}),
    do: source |> AshPhoenix.Form.raw_errors() |> Enum.any?(&(Meanwhile.now(&1) != :error))

  # What is there already is told, and the form now holds that it was, so the next save goes on.
  defp asked(form, sentence, values, state) do
    params = form |> AshPhoenix.Form.params() |> Map.put("opened", Meanwhile.opened(values))

    State.update(state,
      form: AshPhoenix.Form.validate(form, params, errors: false),
      errors: %{},
      form_errors: [sentence]
    )
  end

  # A form of the record is built again on the record as it is, so the next save is held to that.
  defp stale(%{data: %{id: id}, source: %{tenant: tenant}} = source, state) do
    # A master reads it on every site, as the form did.
    tenant = if state.master_user?, do: nil, else: tenant

    case RecordLoader.Default.load_for_edit(state, id, tenant: tenant, actor: state.current_user) do
      {:ok, fresh} ->
        now = fresh.source.data
        merged(source, fresh, now, &of_record(source, &1, now), state, &Map.drop(&1, names(&2)))

      {:error, %{errors: [%NotFound{} | _more]}} ->
        State.update(state,
          errors: %{},
          form_errors: [gettext("Somebody deleted this while you had it open. Nothing is saved.")]
        )

      {:error, _unread} ->
        state
    end
  end

  defp stale(_source, state), do: State.update(state, form_errors: [line()])

  # Two people who both gave a new key: each error says so, and never what the key is.
  defp keys_too(state, source, keys) do
    both =
      for {field, kept} <- keys,
          is_map_key(source.source.attributes, kept),
          moved?(source.data, state.form.source.data, kept),
          into: %{},
          do:
            {field, [gettext("Somebody saved another key meanwhile. Save again to keep yours.")]}

    State.update(state, errors: Map.merge(state.errors, both))
  end

  defp moved?(%{id: id} = seen, %{id: id} = now, kept),
    do: Map.get(seen, kept) != Map.get(now, kept)

  defp moved?(_seen, _gone, _kept), do: false

  defp of_record(source, name, now) do
    mine = Ash.Changeset.get_attribute(source.source, name)
    Meanwhile.who(Map.get(source.data, name), mine, Map.get(now, name))
  end

  defp merged(submitted, form, now, who, state, take_in) do
    changes =
      for %{name: name, type: type} = field <- state.static.fields,
          type != :hidden,
          key <- keys(now, name),
          do: {field, key, who.(key)}

    theirs = for {_field, key, :theirs} <- changes, into: %{}, do: {key, Map.get(now, key)}

    errors =
      for {field, key, :both} <- changes do
        sentence = said(field, key, Map.get(now, key), state)
        if is_tuple(key), do: {field.name, {elem(key, 1), sentence}}, else: {field.name, sentence}
      end

    params = submitted |> AshPhoenix.Form.params() |> take_in.(theirs) |> reopened(now)

    state
    |> State.update(
      form: AshPhoenix.Form.validate(form, params, errors: false),
      field_values: Map.merge(state.field_values, Map.take(theirs, Map.keys(state.field_values))),
      errors: Enum.group_by(errors, &elem(&1, 0), &elem(&1, 1)),
      form_errors: [line()]
    )
    |> RelationHandler.name_picks(Enum.filter(Map.keys(theirs), &is_atom/1))
  end

  # A field, or each row of one that holds a value a row (`MishkaAutomation.Meanwhile.rows/2`).
  defp keys(now, name) do
    for key <- Map.keys(now), key == name or match?({^name, _row}, key), do: key
  end

  defp posted(params, theirs) do
    Enum.reduce(theirs, params, fn
      {{field, row}, value}, params ->
        rows = params[to_string(field)] || %{}
        Map.put(params, to_string(field), Map.put(rows, row, Meanwhile.text(value)))

      {name, value}, params ->
        Map.put(params, to_string(name), Meanwhile.text(value))
    end)
  end

  defp names(theirs), do: Enum.map(theirs, fn {name, _value} -> to_string(name) end)

  defp reopened(%{"opened" => _before} = params, now),
    do: Map.put(params, "opened", Meanwhile.opened(now))

  defp reopened(params, _now), do: params

  defp line do
    gettext(
      "Somebody else saved this while you had it open. What you typed is kept and nothing is saved yet. Look it over, then save again."
    )
  end

  defp said(_field, _key, value, _state) when value in [nil, "", []],
    do: gettext("Somebody emptied this meanwhile. Save again to keep yours.")

  defp said(field, key, value, state) do
    case words(field, key, value, state) do
      nil ->
        gettext("Somebody changed this meanwhile. Save again to keep yours.")

      words ->
        gettext("Somebody changed this to “{$value}” meanwhile. Save again to keep yours.",
          value: words
        )
    end
  end

  # What a picker of records or a list holds are ids and names of the program, so its value is not said.
  defp words(field, key, %Ash.CiString{} = value, state),
    do: words(field, key, to_string(value), state)

  defp words(%{type: :toggle}, _key, true, _state), do: gettext("On")
  defp words(%{type: :toggle}, _key, false, _state), do: gettext("Off")

  defp words(_field, _key, value, _state) when is_number(value) or is_struct(value, Decimal),
    do: Localized.number(value)

  defp words(%{type: type} = field, _key, value, state)
       when type in [:select, :choice_cards, :segmented] do
    field |> choices(state) |> Enum.find_value(&(&1.value == to_string(value) && &1.label))
  end

  defp words(%{type: type}, key, value, _state)
       when type in [:text, :textarea, :number] and is_atom(key) and is_binary(value),
       do: value

  defp words(_field, _key, _value, _state), do: nil

  defp choices(%{options: read}, state) when is_function(read, 1),
    do: state |> read.() |> Helpers.choice_options()

  defp choices(%{options: options}, _state),
    do: options |> Helpers.resolve_translated_options() |> Helpers.choice_options()
end
