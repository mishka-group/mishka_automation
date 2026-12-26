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

    case Enum.find_value(errors, &now/1) do
      nil ->
        state

      :stale ->
        stale(source, state)

      now ->
        merged(form, form, now, &own(source, &1, now), state, &Map.merge(&1, posted(&2)))
    end
  end

  defp now(error) do
    case Meanwhile.now(error) do
      {:ok, now} -> now
      :error -> nil
    end
  end

  # A form of its own keeps what the record was: `opened` says who changed a field.
  defp own(source, name, now) do
    opened = Ash.Changeset.get_attribute(source.source, :opened)
    mine = Ash.Changeset.get_attribute(source.source, name)
    Meanwhile.who(opened, name, mine, Map.get(now, name))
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
          Map.has_key?(now, name),
          do: {field, who.(name)}

    theirs = for {%{name: name}, :theirs} <- changes, into: %{}, do: {name, Map.get(now, name)}
    both = for {field, :both} <- changes, do: field

    params = submitted |> AshPhoenix.Form.params() |> take_in.(theirs) |> reopened(now)

    State.update(state,
      form: AshPhoenix.Form.validate(form, params, errors: false),
      field_values: Map.merge(state.field_values, Map.take(theirs, Map.keys(state.field_values))),
      errors: Map.new(both, &{&1.name, [said(&1, Map.get(now, &1.name), state)]}),
      form_errors: [line()]
    )
  end

  defp posted(theirs),
    do: Map.new(theirs, fn {name, value} -> {to_string(name), Meanwhile.text(value)} end)

  defp names(theirs), do: Enum.map(theirs, fn {name, _value} -> to_string(name) end)

  defp reopened(%{"opened" => _before} = params, now),
    do: Map.put(params, "opened", Meanwhile.opened(now))

  defp reopened(params, _now), do: params

  defp line do
    gettext(
      "Somebody else saved this while you had it open. What you typed is kept and nothing is saved yet. Look it over, then save again."
    )
  end

  defp said(_field, value, _state) when value in [nil, "", []],
    do: gettext("Somebody emptied this meanwhile. Save again to keep yours.")

  defp said(field, value, state) do
    case words(field, value, state) do
      nil ->
        gettext("Somebody changed this meanwhile. Save again to keep yours.")

      words ->
        gettext("Somebody changed this to “{$value}” meanwhile. Save again to keep yours.",
          value: words
        )
    end
  end

  # What a picker or a list holds are ids and names of the program, so its value is not said.
  defp words(%{type: :select} = field, value, state) do
    field |> choices(state) |> Enum.find_value(&(&1.value == to_string(value) && &1.label))
  end

  defp words(%{type: type}, value, _state) when type in [:text, :textarea] and is_binary(value),
    do: value

  defp words(_field, value, _state) when is_number(value) or is_struct(value, Decimal),
    do: Localized.number(value)

  defp words(_field, _value, _state), do: nil

  defp choices(%{options: read}, state) when is_function(read, 1),
    do: state |> read.() |> Helpers.choice_options()

  defp choices(%{options: options}, _state),
    do: options |> Helpers.resolve_translated_options() |> Helpers.choice_options()
end
