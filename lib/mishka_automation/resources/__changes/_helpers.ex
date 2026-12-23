# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.Helpers do
  @moduledoc """
  What the changes of the resources share: a card's end and reminder times, the refusal of a
  level answer, whether a person asks inside their own site, a value taken only when none is
  given, a field's refusal, what an action refuses before it writes, the refusal of a write that
  came too late, and the job of an export's file.
  """

  alias Ash.Changeset
  alias Ash.Error.Changes.{InvalidAttribute, StaleRecord}

  @doc """
  The earlier of a time and a limit; with no limit (`nil`) the time stays.

      iex> at = ~U[2026-12-09 10:00:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.earliest(at, nil)
      ~U[2026-12-09 10:00:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.earliest(at, ~U[2026-12-09 09:00:00Z])
      ~U[2026-12-09 09:00:00Z]
  """
  @spec earliest(DateTime.t(), DateTime.t() | nil) :: DateTime.t()
  def earliest(at, nil), do: at
  def earliest(at, limit), do: if(DateTime.compare(at, limit) == :gt, do: limit, else: at)

  @doc """
  When a card's reminder is due: the card's settings (`remind_after`, in minutes) after `now`;
  `nil` when the settings ask for no reminder (`0`).

      iex> now = ~U[2026-12-09 10:00:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.remind_at(now, %{remind_after: 30})
      ~U[2026-12-09 10:30:00Z]
      iex> MishkaAutomation.Resources.Changes.Helpers.remind_at(now, %{remind_after: 0})
      nil
  """
  @spec remind_at(DateTime.t(), %{:remind_after => non_neg_integer(), optional(atom()) => term()}) ::
          DateTime.t() | nil
  def remind_at(_now, %{remind_after: 0}), do: nil
  def remind_at(now, %{remind_after: minutes}), do: DateTime.add(now, minutes * 60, :second)

  @doc "The error a change returns when a level answer is refused, with the sentence the person reads."
  @spec refuse_answer(String.t()) :: {:error, Exception.t()}
  def refuse_answer(message) do
    {:error, InvalidAttribute.exception(field: :answer, message: message)}
  end

  @doc "`changeset` with `value` as its `field`, unless the field has one already."
  @spec unless_given(Changeset.t(), atom(), term()) :: Changeset.t()
  def unless_given(changeset, field, value) do
    case Changeset.get_attribute(changeset, field) do
      nil -> Changeset.force_change_attribute(changeset, field, value)
      _given -> changeset
    end
  end

  @doc "`changeset` refused at `field` with the sentence the person reads."
  @spec refuse(Changeset.t(), atom(), String.t()) :: Changeset.t()
  def refuse(changeset, field, message),
    do: Changeset.add_error(changeset, InvalidAttribute.exception(field: field, message: message))

  @doc """
  Says what `changeset`'s action refuses once it runs, so it can be known before a person is asked
  to approve the call (`refusals/1`). `check` is what the change's own `before_action` decides by:
  it is given the changeset and answers it, with its errors when it refuses. It only reads.
  """
  @spec foreseen(Changeset.t(), (Changeset.t() -> Changeset.t())) :: Changeset.t()
  def foreseen(changeset, check) when is_function(check, 1),
    do: Changeset.put_context(changeset, :foreseen, [check | changeset.context[:foreseen] || []])

  @doc """
  `changeset` as the checks its changes named with `foreseen/2` answer it, in the order they were
  named: the first that refuses ends them. Nothing is written.
  """
  @spec refusals(Changeset.t()) :: Changeset.t()
  def refusals(changeset) do
    (changeset.context[:foreseen] || [])
    |> Enum.reverse()
    |> Enum.reduce_while(changeset, fn check, changeset ->
      case check.(changeset) do
        %{valid?: false} = refused -> {:halt, refused}
        passed -> {:cont, passed}
      end
    end)
  end

  @doc """
  `changeset`, whose filter lets it write only while the record is as it was read, refused with the
  error `late` gives when another write came first, in place of the data layer's stale record.
  """
  @spec told_late(Changeset.t(), (-> Exception.t())) :: Changeset.t()
  def told_late(changeset, late) do
    Changeset.after_transaction(changeset, fn
      changeset, {:error, error} ->
        case Ash.Error.to_error_class(error) do
          %{errors: [%StaleRecord{} | _]} ->
            {:error, Ash.Error.to_error_class(late.(), changeset: changeset)}

          _other ->
            {:error, error}
        end

      _changeset, written ->
        written
    end)
  end

  @doc """
  The job of an export's file: `written` makes it as the person who asked, then `tell` says it is
  there. With that person gone, the request ends failed with nothing in it.
  """
  @spec build_export(
          Changeset.t(),
          (Changeset.t(), struct() -> Changeset.t()),
          (struct() -> term())
        ) :: Changeset.t()
  def build_export(changeset, written, tell) do
    changeset
    |> Changeset.before_action(fn changeset ->
      case MishkaAutomation.Engine.Actor.lookup(%{"id" => changeset.data.user_id}) do
        {:ok, maker} when not is_nil(maker) -> written.(changeset, maker)
        _gone -> Changeset.force_change_attributes(changeset, state: :failed, count: 0)
      end
    end)
    |> Changeset.after_action(fn _changeset, export ->
      tell.(export)
      {:ok, export}
    end)
  end

  @doc """
  Whether a person may act in a site: nobody may not, a master (no `site_id`) may in every site,
  and a site's person only in their own.

      iex> alias MishkaAutomation.Resources.Changes.Helpers
      iex> Helpers.own_site?(nil, "site-1")
      false
      iex> Helpers.own_site?(%{site_id: nil}, "site-1")
      true
      iex> Helpers.own_site?(%{site_id: "site-1"}, "site-2")
      false
  """
  @spec own_site?(%{:site_id => term(), optional(atom()) => term()} | nil, term()) :: boolean()
  def own_site?(nil, _tenant), do: false
  def own_site?(%{site_id: nil}, _tenant), do: true
  def own_site?(%{site_id: site_id}, tenant), do: site_id == tenant
end
