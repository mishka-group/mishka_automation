# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.VoiceModel do
  @moduledoc """
  The model a site writes its voice notes out with (#316, "Model for voice notes" in Settings,
  Knowledge): a recording kept in Capture is sent to it once, and the note holds the words.

  None is set until a person picks one (`pick/3`): Capture refuses a recording with `none/0`, and
  nothing is sent anywhere. The work is done by the installed parser that reads `audio/mpeg` and
  names the site's model providers (`parser/0`, `c:MishkaAutomation.Knowledge.Parser.offers/1`);
  the AI part brings one, and with none installed Settings does not show the part.

  ## The site's choice

  Kept in the core's settings under `"automation.knowledge.voice_model"` (`site/1` reads it from
  memory, no query): `%{"model" => id, "settings" => %{"provider" => slug, "price_minute" =>
  "0.0045"}}`. The price is what the person typed from the provider's page, in dollars for one
  minute: the price list has none. Without it the calls are kept as ones whose price is not known.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.Settings.Store

  @key "automation.knowledge.voice_model"

  @typedoc "A site's voice model, as `site/1` reads it."
  @type picked :: %{
          parser: module(),
          model: String.t(),
          settings: map(),
          price_minute: float() | nil
        }

  @doc "The settings key a site's voice model is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "Why a recording is refused on a site with no model for voice notes."
  @spec none() :: String.t()
  def none,
    do: gettext("Set a model for voice notes in Settings, Knowledge, to keep a recording.")

  @doc "The installed parser that writes recordings out with a model of the site, or nil."
  @spec parser() :: module() | nil
  def parser do
    with parser when is_atom(parser) and not is_nil(parser) <- Parser.naming("audio/mpeg"),
         true <- Code.ensure_loaded?(parser) and function_exported?(parser, :offers, 1) do
      parser
    else
      _none -> nil
    end
  end

  @doc "The voice model `site_id` picked, or nil while none is on (no query)."
  @spec site(String.t()) :: picked() | nil
  def site(site_id) do
    with %{"model" => model} = kept when is_binary(model) and model != "" <-
           Store.own(@key, site_id),
         parser when not is_nil(parser) <- parser() do
      settings = kept["settings"] || %{}
      %{parser: parser, model: model, settings: settings, price_minute: price(settings)}
    else
      _off -> nil
    end
  end

  defp price(%{"price_minute" => typed}) when is_binary(typed) do
    case Decimal.parse(typed) do
      {price, ""} -> Decimal.to_float(price)
      _not_a_price -> nil
    end
  end

  defp price(_untyped), do: nil

  @doc """
  Turns `site_id`'s voice model on as `actor` (who holds Automation's settings area):
  `%{"provider" => slug, "model" => id, "price_minute" => Decimal | nil}`. A model the provider
  does not offer is refused with a sentence.
  """
  @spec pick(map(), String.t(), map()) :: :ok | {:error, String.t()}
  def pick(actor, site_id, %{"provider" => provider, "model" => model} = attrs) do
    settings =
      case attrs["price_minute"] do
        nil -> %{"provider" => provider}
        price -> %{"provider" => provider, "price_minute" => Decimal.to_string(price, :normal)}
      end

    with {:ok, parser} <- installed(),
         {:ok, _model} <- parser.model(%{site_id: site_id, settings: settings}, model),
         {:ok, _kept} <-
           Store.put(actor, site_id, @key, %{"model" => model, "settings" => settings}) do
      :ok
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _refused} -> refused()
    end
  end

  defp installed do
    case parser() do
      nil -> {:error, gettext("No installed plugin writes a recording out.")}
      parser -> {:ok, parser}
    end
  end

  @doc "The model `picked` (`site/1`) names on `site_id`, or why it cannot be used now."
  @spec model(picked(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def model(%{parser: parser} = picked, site_id),
    do: parser.model(%{site_id: site_id, settings: picked.settings}, picked.model)

  @doc "Turns `site_id`'s voice model off as `actor`: a recording is refused again."
  @spec off(map(), String.t()) :: :ok | {:error, String.t()}
  def off(actor, site_id) do
    case Store.put(actor, site_id, @key, %{}) do
      {:ok, _kept} -> :ok
      {:error, _refused} -> refused()
    end
  end

  defp refused, do: {:error, gettext("You may not change the model for voice notes.")}
end
