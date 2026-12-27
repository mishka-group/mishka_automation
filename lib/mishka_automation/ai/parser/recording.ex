# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Parser.Recording do
  @moduledoc """
  The parser of recordings (#316): a voice note, a call or a meeting is written out to text by the
  model the site picked for it, so its note is found by the words that were said. It reads mp3,
  m4a, mp4, wav, webm and ogg.

  The model is the site's own choice under "Model for voice notes" in Settings, Knowledge
  (`MishkaAutomation.Knowledge.VoiceModel`), on one of its model providers
  (`c:MishkaAutomation.AI.Provider.transcribes/1`). With none picked a recording is refused with a
  sentence that says so, never read as a text, and nothing is sent. So is one larger than the
  model takes: it is not cut in pieces.

  The call is `ReqLLM.transcribe_detailed/3`, sent as every call of Knowledge is
  (`MishkaAutomation.AI.OnProvider.call/4`): the budget gate holds the price of the recording's
  length (`MishkaAutomation.AI.Recording.most_seconds/1`), then the provider's keys in order, its
  limits a minute and its usage row (job `knowledge.transcribe`), which keeps the seconds. It is
  not tried again: a refusal, a slow down and a budget with no room are each a sentence, and the
  capture ends with it.

  ## What it answers

  The text as paragraphs, its language when the provider says it, and `seconds`, its length: the
  provider's number, else what the file says. An answer with no words is a sentence too.

  It is asked with `site_id` in the options, as Capture hands it over
  (`MishkaAutomation.Knowledge.Capture.read/3`), with `media_type`, `name` and `who`; without a
  site there is no model to ask.

      config :mishka_automation, MishkaAutomation.AI.Parser.Recording,
        receive_timeout: 300_000,
        req_http_options: []

  A call takes at most the shorter of `receive_timeout` milliseconds (five minutes) and the
  provider's own timeout.
  """

  use MishkaAutomation.Knowledge.Parser,
    key: "recording",
    label: "Recordings, with a model for voice notes",
    summary:
      "Writes out what is said in a recording with a model of one of the site's providers.",
    media_types: [
      "audio/mpeg",
      "audio/mp3",
      "audio/mp4",
      "audio/m4a",
      "audio/x-m4a",
      "audio/wav",
      "audio/x-wav",
      "audio/webm",
      "audio/ogg"
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.{OnProvider, Recording}
  alias MishkaAutomation.Knowledge.Parser.Text
  alias MishkaAutomation.Knowledge.VoiceModel

  # The names a browser or a phone gives a format, as ReqLLM knows it.
  @named %{
    "audio/mp3" => "audio/mpeg",
    "audio/m4a" => "audio/mp4",
    "audio/x-m4a" => "audio/mp4",
    "audio/x-wav" => "audio/wav"
  }

  @impl true
  def offers(site_id), do: OnProvider.offers(site_id, :transcribes)

  @impl true
  def model(%{site_id: site_id, settings: settings}, id) do
    with {:ok, %{model: model}} <-
           OnProvider.find(site_id, settings["provider"], id, :transcribes),
         do: {:ok, %{id: model.id, label: model.name, price_minute: model.price_minute}}
  end

  @impl true
  def takes(%{size: size, site_id: site_id}) do
    with {:ok, _picked, _found} <- model_for(size, site_id), do: :ok
  end

  @impl true
  def parse(bytes, options) do
    with {:ok, picked, found} <- model_for(byte_size(bytes), options[:site_id]),
         {:ok, %{result: result}, %{seconds: seconds}} <- asked(bytes, found, picked, options) do
      blocks(result, seconds)
    else
      {:snooze, _seconds} -> {:error, gettext("The provider asked to slow down.")}
      {_held_or_error, sentence} -> {:error, sentence}
    end
  end

  # The site's model for voice notes, when it takes a recording of `size` bytes.
  defp model_for(size, site_id) when is_binary(site_id) do
    with %{} = picked <- VoiceModel.site(site_id),
         {:ok, found} <-
           OnProvider.find(site_id, picked.settings["provider"], picked.model, :transcribes),
         :ok <- fits(size, found.model) do
      {:ok, picked, found}
    else
      nil -> {:error, VoiceModel.none()}
      {:error, _sentence} = refused -> refused
    end
  end

  defp model_for(_size, _no_site), do: {:error, VoiceModel.none()}

  defp fits(size, %{max_bytes: most} = model) when size > most do
    {:error,
     gettext("{$model} takes a recording of {$size} MB at most. Keep a shorter one.",
       model: model.name,
       size: div(most, 1_000_000)
     )}
  end

  defp fits(_size, _model), do: :ok

  defp asked(bytes, found, picked, %{site_id: site_id} = options) do
    type = Map.get(@named, options[:media_type], options[:media_type] || "audio/mpeg")
    priced = put_in(found.model.price_minute, picked.price_minute || found.model.price_minute)

    OnProvider.call(
      site_id,
      priced,
      [
        texts: [options[:name] || gettext("A recording")],
        who: options[:who],
        seconds: Recording.seconds(bytes),
        most_seconds: Recording.most_seconds(bytes)
      ] ++ opts(),
      fn _name, options ->
        ReqLLM.transcribe_detailed(
          found.model.spec,
          {:binary, bytes, type},
          sent(options, found.model)
        )
      end
    )
  end

  # The provider's options ReqLLM leaves out. Every model but Whisper answers plain JSON only
  # (OpenAI's `gpt-transcribe` refuses `verbose_json`, which ReqLLM asks for).
  defp sent(options, %{id: id}) do
    format = if id =~ "whisper", do: [], else: [response_format: "json"]

    [max_retries: 0] ++ Keyword.update(options, :provider_options, format, &(&1 ++ format))
  end

  # OpenAI says the seconds it bills in `usage`, where ReqLLM reads tokens alone: they become the
  # answer's `duration`, which ReqLLM hands on.
  defp billed_seconds(request),
    do: Req.Request.append_response_steps(request, billed_seconds: &named/1)

  defp named({request, %{body: %{"usage" => %{"seconds" => seconds}} = body} = response}),
    do: {request, %{response | body: Map.put_new(body, "duration", seconds)}}

  defp named(answered), do: answered

  defp opts do
    env = Application.get_env(:mishka_automation, __MODULE__, [])

    [
      kind: :transcribe,
      job: "knowledge.transcribe",
      counted: &counted/1,
      receive_timeout: Keyword.get(env, :receive_timeout, 300_000),
      could_not: &gettext("The provider could not write this recording out: {$why}", why: &1),
      req_http_options: [plugins: [&billed_seconds/1]] ++ Keyword.get(env, :req_http_options, [])
    ]
  end

  # Its `total_cost` is 0 for a model ReqLLM knows no price of, so only the cost the provider
  # itself names counts.
  defp counted(%{result: result, call_metadata: metadata}) do
    usage = metadata[:usage] || %{}
    provider = usage[:provider_cost] || %{}

    %{
      seconds: result.duration_in_seconds && ceil(result.duration_in_seconds),
      tokens: usage[:input_tokens],
      cost: provider[:cost]
    }
  end

  defp blocks(%{text: text, language: language}, seconds) do
    case text |> String.trim() |> Text.paragraphs() do
      [] ->
        {:error, gettext("No words were heard in this recording. It stays in the media library.")}

      blocks ->
        {:ok, %{title: nil, language: language, blocks: blocks, seconds: seconds}}
    end
  end
end
