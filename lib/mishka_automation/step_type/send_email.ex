# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.SendEmail do
  @moduledoc """
  Sends one email through the site's own mail provider (#156), the path a run's owner is told by
  (`MishkaAutomation.Resources.Notifiers.TellOwner`): `MishkaCmsCore.Mail.email/2`, then
  `MishkaCmsCore.Mail.deliver/2` with the purpose `"automation_step"`. Its `to`, `subject` and
  `body` may hold `{{path}}` placeholders, filled from the run
  (`"Welcome, {{input.user.name}}"`).

  The step itself sends nothing (`repeat: :ours`): it fills the email and answers one effect
  (`MishkaAutomation.Effect`), which the engine writes once with the step's settle and delivers
  once (`deliver/2`) with the step's key as the email's `idempotency_key`, so a step run again
  after a crash, or a delivery tried again, never sends it twice. A site with no ready provider
  fails the delivery, which is tried again later.

  Its output holds a `made` line that a finished run lists under "What it produced". The run ends
  before the email is on its way, so the line says that it waits to be sent, and is written again
  once that is known (`answered/2`, `undelivered/3`): the provider took it, or why it was not sent.

  It reaches outside the site (`effect: :outside`): a sandbox run writes the email down
  (`preview/2`) and sends nothing.
  """

  use MishkaAutomation.StepType,
    key: "cms.send_email",
    label: "Send an email",
    summary: "Sends one email through the site's mail provider.",
    kind: :tool,
    effect: :outside,
    repeat: :ours,
    outcomes: ["sent"],
    settings: MishkaAutomation.StepType.SendEmail.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query
  require Logger

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Helpers.Email
  alias MishkaAutomation.StepRun
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaAutomation.Tools.Handed
  alias MishkaCmsCore.Mail
  alias MishkaCmsCore.Mail.Delivery

  @key "cms.send_email"

  # The line of a step is written by the engine, never by a person.
  @engine %{private: %{ash_oban?: true}}

  defmodule Settings do
    @moduledoc "Whom the email goes to, its subject and its text; `{{path}}` takes a value of the run."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :to, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=320)"

      field :subject, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=200)"

      field :body, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"
    end
  end

  defmodule Output do
    @moduledoc "What an email step hands on: the email it sent."
    use GuardedStruct

    guardedstruct do
      field :to, String.t(), derives: "validate(string)", doc: "The address it went to."
      field :subject, String.t(), derives: "validate(string)", doc: "Its subject, filled."
      field :made, list(), derives: "validate(list)", doc: "The line a finished run lists."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The site's mail provider."
  def need, do: MishkaAutomation.Template.Mail.need()

  @impl MishkaAutomation.StepType
  @doc "The email it sent."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{to: gettext("Send to"), subject: gettext("Subject"), body: gettext("Text")}

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the email, filled from the run."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context), do: filled(settings, context[:data] || %{})

  @impl MishkaAutomation.StepType
  @doc "An output like a real one."
  @spec sample(struct(), map()) :: map()
  def sample(settings, context),
    do: settings |> filled(context[:data] || %{}) |> Map.take(["to", "subject"])

  @impl MishkaAutomation.StepType
  @doc """
  The email as the card a person lets the step run on says it: whom it goes to, its subject and its
  text, filled from the run, a secret hidden.
  """
  def card(settings, context) do
    data = context[:data] || %{}
    place = gettext("What it sends")
    email = filled(settings, Lines.received(data))

    said = [
      {gettext("To"), email["to"]},
      {gettext("Subject"), email["subject"]},
      {gettext("Text"), email["body"]}
    ]

    %{
      prompt: plain("default", gettext_noop("An email to {$to}"), to: Handed.clean(email["to"])),
      body: said |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(said, place),
      handed: Handed.seal(filled(settings, data))
    }
  end

  @impl MishkaAutomation.StepType
  @doc "Whether the email could go out: one address, a subject and a text, filled from the run."
  @spec dry_check(struct(), map()) :: MishkaAutomation.StepType.DryCheck.answer()
  def dry_check(settings, context) do
    email = filled(settings, context[:data] || %{})

    cond do
      not address?(email["to"]) ->
        {:refuses,
         plain("default", gettext_noop("\"{$to}\" is no email address."), to: email["to"])}

      String.trim(email["subject"]) == "" ->
        {:refuses, gettext("The email would have no subject.")}

      String.trim(email["body"]) == "" ->
        {:refuses, gettext("The email would have no text.")}

      true ->
        {:accepts, gettext("The email has an address, a subject and a text.")}
    end
  end

  defp address?(to), do: String.match?(to, ~r/\A[^@\s]+@[^@\s]+\z/)

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    email = filled(settings, data)

    case String.contains?(email["to"], "@") do
      true ->
        {:ok,
         %{
           outcome: "sent",
           output: %{
             "to" => email["to"],
             "subject" => email["subject"],
             "made" => [line(:waiting, email["to"])]
           },
           effects: [%{payload: Map.put(email, "actor_id", actor_id(context[:actor]))}]
         }}

      false ->
        {:error,
         %{
           message: gettext("There is no address to send the email to."),
           retryable: false
         }}
    end
  end

  defp filled(settings, data),
    do: %{
      "to" => Helpers.written(settings.to, data),
      "subject" => Helpers.written(settings.subject, data),
      "body" => Helpers.written(settings.body, data)
    }

  defp actor_id(%{id: id}), do: id
  defp actor_id(_nobody), do: nil

  defp actor(id) when is_binary(id), do: %{id: id}
  defp actor(_nobody), do: nil

  @impl MishkaAutomation.StepType
  @doc """
  Delivers the email a step answered (`MishkaAutomation.Effect`) through the site's provider,
  with the step's key as its `idempotency_key`, about the step's own record, by which the provider's
  answer finds it. A plugin of the core that stopped it is not a failure, and the line says so; a
  site with no ready provider is, and the delivery is tried again.
  """
  @spec deliver(map(), map()) :: :ok | {:error, term()}
  def deliver(payload, %{site_id: site_id, step_run_id: step_run_id, key: key}) do
    body = payload["body"] || ""

    site_id
    |> Mail.email(
      to: payload["to"],
      subject: payload["subject"],
      html: Email.paragraphs(body),
      text: body
    )
    |> Mail.deliver(
      site_id: site_id,
      purpose: "automation_step",
      idempotency_key: "automation_step/#{key}",
      about: {StepRun, step_run_id},
      actor: actor(payload["actor_id"])
    )
    |> case do
      {:ok, :suppressed} -> say({:refused, :suppressed}, payload["to"], step_run_id, site_id)
      {:ok, _queued} -> :ok
      {:error, reason} -> {:error, Mail.describe(reason)}
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The last try to hand the email over failed: the step's line says that it was not sent, and why."
  @spec undelivered(map(), map(), String.t()) :: :ok
  def undelivered(payload, %{site_id: site_id, step_run_id: step_run_id}, why),
    do: say({:not_sent, why}, payload["to"], step_run_id, site_id)

  @doc """
  What the site's provider answered to the email of a step, from the core's mail events
  (`MishkaAutomation.Hooks.EmailTaken`, `EmailRefused`, `EmailNoProvider`), written as the step's
  line: `:sent`, or `{:refused, reason}` once it will not be tried again. The email is read once by
  its id. One the core did not take, for want of a provider, is left to the outbox, which tries again.
  """
  @spec answered(map(), :sent | {:refused, term()}) :: :ok
  def answered(%{delivery_id: id, site_id: site_id}, answer) do
    about = to_string(StepRun)

    Delivery
    |> Ash.Query.filter(id == ^id and about_resource == ^about and not is_nil(provider))
    |> Ash.Query.select([:about_id, :recipient])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %Delivery{about_id: step_run_id, recipient: to}} ->
        say(answer, to, step_run_id, site_id)

      _another ->
        :ok
    end
  end

  # One write, and none for the email a plugin asked for after a step of another type.
  defp say(answer, to, step_run_id, site_id) do
    StepRun
    |> Ash.Query.filter(id == ^step_run_id and type == ^@key)
    |> Ash.bulk_update(:say_made, %{lines: %{"made" => [line(answer, to)]}},
      tenant: site_id,
      authorize?: false,
      context: @engine,
      return_errors?: true,
      notify?: true
    )
    |> case do
      %{status: :success} ->
        :ok

      %{errors: errors} ->
        Logger.warning(
          "[MishkaAutomation] the line of email step #{step_run_id} was not written: #{Enum.map_join(errors, " ", &Exception.message/1)}"
        )
    end
  end

  defp line(:waiting, to),
    do: made(gettext_noop("The email to {$to} is waiting to be sent"), to: to)

  defp line(:sent, to), do: made(gettext_noop("An email was sent to {$to}"), to: to)
  defp line({:refused, reason}, to), do: line({:not_sent, Mail.describe(reason)}, to)

  defp line({:not_sent, why}, to),
    do: made(gettext_noop("The email to {$to} was not sent: {$why}"), to: to, why: why)

  defp made(sentence, values), do: "default" |> plain(sentence, values) |> Made.line()
end
