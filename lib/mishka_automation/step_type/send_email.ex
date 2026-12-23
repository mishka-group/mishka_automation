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
  fails the delivery, which is tried again later. Its output holds a `made` line ("An email was
  sent to ana@example.org") that a finished run lists under "What it produced".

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

  alias MishkaAutomation.Helpers.Email
  alias MishkaAutomation.StepType.{Helpers, Made}
  alias MishkaCmsCore.Mail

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
             "made" => [
               Made.line(
                 plain("default", gettext_noop("An email was sent to {$to}"), to: email["to"])
               )
             ]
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
  with the step's key as its `idempotency_key`. A plugin of the core that stopped it is not a
  failure; a site with no ready provider is, and the delivery is tried again.
  """
  @spec deliver(map(), map()) :: :ok | {:error, term()}
  def deliver(payload, %{site_id: site_id, run_id: run_id, key: key}) do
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
      about: {MishkaAutomation.Run, run_id},
      actor: actor(payload["actor_id"])
    )
    |> case do
      {:ok, _sent} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
