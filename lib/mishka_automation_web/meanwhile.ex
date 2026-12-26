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

  Nothing typed is lost, and nothing is written until the second press. A save refused for another
  reason is left as gervaz words it. The refusal itself is `MishkaAutomation.Meanwhile`'s for a form
  that is a resource of its own, and `MishkaAutomation.Resources.Changes.StillAsOpened`'s for a form
  of the record.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Query.NotFound
  alias MishkaAutomation.Meanwhile
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Form.Web.DataLoader.RecordLoader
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
            stale(source, state)

          {:ok, now} ->
            who = Meanwhile.who(error)
            merged(form, form, now, &Map.get(who, &1, :nobody), state, &posted/2)
        end
    end
  end

  @doc "Whether a refused save of `form` was refused since somebody else saved meanwhile."
  @spec crossed?(Phoenix.HTML.Form.t()) :: boolean()
  def crossed?(%{source: source}),
    do: source |> AshPhoenix.Form.raw_errors() |> Enum.any?(&(Meanwhile.now(&1) != :error))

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

  defp of_record(source, name, now) do
    mine = Ash.Changeset.get_attribute(source.source, name)
    who(Map.get(source.data, name), mine, Map.get(now, name))
  end

  defp who(before, before, before), do: :nobody
  defp who(before, before, _now), do: :theirs
  defp who(before, _mine, before), do: :mine
  defp who(_before, same, same), do: :nobody
  defp who(_before, _mine, _now), do: :both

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

    State.update(state,
      form: AshPhoenix.Form.validate(form, params, errors: false),
      field_values: Map.merge(state.field_values, Map.take(theirs, Map.keys(state.field_values))),
      errors: Enum.group_by(errors, &elem(&1, 0), &elem(&1, 1)),
      form_errors: [line()]
    )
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

  # What a picker or a list holds are ids and names of the program, so its value is not said.
  defp words(_field, _key, value, _state) when is_number(value) or is_struct(value, Decimal),
    do: Localized.number(value)

  defp words(%{type: :select} = field, _key, value, state) do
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
