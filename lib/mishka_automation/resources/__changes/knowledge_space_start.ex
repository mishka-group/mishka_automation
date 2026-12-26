# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeSpaceStart do
  @moduledoc """
  The start of a `MishkaAutomation.KnowledgeSpace` (`:start`, `:master_start`), inside its
  transaction:

    * the embedder must be installed (`MishkaAutomation.Knowledge.Embedder.fetch/1`), its settings
      right for its own settings module, and the model one it offers; the space takes the model's
      size (none when the model does not say: the first answer decides);
    * a model that already embeds the site live, with the same settings, is refused;
    * a space that was building is retired, since this start replaces it;
    * the space is live at once when the site has none, so search uses what is embedded while the
      rest fills; else it builds beside the live one (`MishkaAutomation.Knowledge.Embedding`);
    * `pieces` is the site's pieces now, what Settings counts the progress against.

  Once committed, the node's cache of the live space is told, the first batch is queued, and a
  retired space's vectors are queued for deletion. Three queries and one update a replaced space.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Embedder, Embedding, Spaces}
  alias MishkaAutomation.{KnowledgePiece, KnowledgeSpace}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&started/1)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, space} ->
        Spaces.forget(space.site_id)
        AshOban.run_trigger(space, :embed, tenant: space.site_id)
        {:ok, space}

      _changeset, error ->
        error
    end)
  end

  defp started(changeset) do
    key = Ash.Changeset.get_attribute(changeset, :embedder)
    id = Ash.Changeset.get_attribute(changeset, :model)
    site_id = changeset.tenant

    with {:ok, embedder} <- embedder(key),
         {:ok, settings} <- settings(embedder, Ash.Changeset.get_attribute(changeset, :settings)),
         {:ok, model} <- model(embedder, %{site_id: site_id, settings: settings}, id),
         {:ok, live} <- replaced(site_id, key, id, settings) do
      changeset
      |> Ash.Changeset.force_change_attributes(%{
        settings: settings,
        dimensions: model.dimensions,
        state: if(live, do: :building, else: :live),
        live_at: if(live, do: nil, else: DateTime.utc_now()),
        pieces: Ash.count!(KnowledgePiece, tenant: site_id, authorize?: false)
      })
    else
      {:error, field, sentence} ->
        Ash.Changeset.add_error(changeset, field: field, message: sentence)
    end
  end

  defp embedder(key) do
    case Embedder.fetch(key) do
      {:ok, embedder} -> {:ok, embedder}
      :error -> {:error, :embedder, gettext("This embedder is not installed.")}
    end
  end

  defp settings(embedder, attrs) do
    case Embedder.settings(embedder, attrs) do
      {:ok, settings} -> {:ok, settings}
      {:error, sentence} -> {:error, :settings, sentence}
    end
  end

  defp model(embedder, context, id) do
    case Embedder.model(embedder, context, id) do
      {:ok, model} -> {:ok, model}
      {:error, sentence} -> {:error, :model, sentence}
      :error -> {:error, :model, gettext("The embedder does not offer this model.")}
    end
  end

  # The live space, after retiring the one that was building; a start of the live space's own
  # model and settings is refused.
  defp replaced(site_id, key, id, settings) do
    spaces =
      KnowledgeSpace
      |> Ash.Query.filter(state in [:building, :live])
      |> Ash.read!(tenant: site_id, authorize?: false)

    live = Enum.find(spaces, &(&1.state == :live))

    case live do
      %{embedder: ^key, model: ^id, settings: kept} when is_map(kept) ->
        same?(kept, settings)

      _other ->
        false
    end
    |> case do
      true ->
        {:error, :model, gettext("This model already embeds this site.")}

      false ->
        for %{state: :building} = building <- spaces, do: retire(building)
        {:ok, live}
    end
  end

  # What a provider's list says of the model may change (its price); the vectors stay the same.
  defp same?(kept, settings),
    do: Map.drop(kept, ["price_in", "context"]) == Map.drop(settings, ["price_in", "context"])

  defp retire(space) do
    space
    |> Ash.Changeset.for_update(:retire, %{}, tenant: space.site_id, authorize?: false)
    |> Ash.update!()
    |> Embedding.purge_later()
  end
end
