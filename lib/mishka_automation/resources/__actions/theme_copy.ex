# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.ThemeCopy do
  @moduledoc """
  The body of `MishkaAutomation.Theme.Agent`'s actions: `:step` of `MishkaAutomation.Theme` as the
  call's actor on the call's site. A refusal is an error on the argument it is about, with its
  sentence.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.Hub.AnswerSize
  alias MishkaAutomation.Theme
  alias MishkaAutomation.Theme.{Bundle, Source}
  alias MishkaCmsCore.Localized

  @impl true
  def run(_input, _opts, %{tenant: nil}),
    do: refused(:site, gettext("Name the site to work on."))

  def run(%{arguments: arguments} = input, opts, context) do
    case step(opts[:step], arguments, context, input.context[:shared]) do
      {:ok, said} -> {:ok, said}
      {:error, {field, sentence}} -> refused(field, sentence)
      {:error, sentence} -> refused(field(opts[:step]), sentence)
    end
  end

  # In a field of its own: the hub adds its own words beside an answer.
  defp step(:export, asked, context, _shared) do
    # Under the hub's own cap, which would shorten a long text of the bundle.
    most =
      if asked.whole,
        do: Bundle.limits()[:call_bytes],
        else: div(AnswerSize.of(context.tenant)[:bytes] * 9, 10)

    opts = [parts: asked[:parts], names: asked[:names], after: asked[:after], most: most]

    case Theme.export(context.tenant, context.actor, opts) do
      {:ok, {bundle, next}} -> {:ok, %{"bundle" => bundle, "next" => next}}
      {:ok, bundle} -> {:ok, %{"bundle" => bundle}}
      refused -> refused
    end
  end

  defp step(:compare, asked, context, shared) do
    with {:ok, bundle} <- Source.bundle(asked, shared),
         do: Theme.compare(context.tenant, context.actor, bundle, shared)
  end

  defp step(:bring, asked, context, shared) do
    opts = [import_id: asked[:import_id], leave_blocked: asked.leave_blocked, shared: shared]

    with {:ok, bundle} <- Source.bundle(asked, shared),
         do: Theme.bring(context.tenant, context.actor, bundle, opts)
  end

  defp step(:publish, asked, context, shared),
    do: Theme.publish(context.tenant, context.actor, asked.import_id, shared)

  defp step(:undo, asked, context, shared),
    do: Theme.undo(context.tenant, context.actor, asked.import_id, shared)

  defp field(:export), do: :parts
  defp field(step) when step in [:compare, :bring], do: :bundle
  defp field(_publish_or_undo), do: :import_id

  defp refused(field, sentence),
    do: {:error, InvalidArgument.exception(field: field, message: Localized.unmark(sentence))}
end
