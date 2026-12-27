# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.PullRequestSetup do
  @moduledoc """
  The Setup of an Open a pull request step (`MishkaAutomation.Coding.Hosts.GitHub.PullRequest`):
  the site's GitHub connections by name, then the repositories the chosen one reaches, searched and
  a page at a time (`MishkaAutomation.Coding.RepositoryPicker`, read off the page's
  process by `MishkaAutomation.Coding.RepositoryPickerHandler`), then the branch, the tree and
  the words of the pull request. Saved as it is typed (`MishkaAutomation.Builder.Typed`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.Builder.{AskSetup, SetupForm, SetupNeed, Typed}

  alias MishkaAutomation.Coding.Hosts.GitHub.{PullRequestSetup, Signed}
  alias MishkaAutomation.Coding.{RepositoryPicker, RepositoryPickerHandler}
  alias MishkaAutomation.Shapes

  @texts ~w(connection repository branch tree base title body issue task)

  mishka_gervaz do
    form do
      identity do
        name :github_pull_request_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :connection, :select do
          live_errors true
          readonly &AskSetup.looking?/1
          options &PullRequestSetup.connections/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Connection") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick a GitHub connection") end

            description &PullRequestSetup.connection_line/1
          end
        end

        field :repository, :relation do
          mode :search
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Repository") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the repositories by name") end

            empty_text fn ->
              dgettext("mishka_gervaz", "None by that name. Write the whole owner/name.")
            end
          end
        end

        field :branch, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Pushed branch") end
            placeholder fn -> "{{steps.task.output.branch}}" end
          end
        end

        field :tree, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tree the checks ran on") end
            placeholder fn -> "{{steps.task.output.tree}}" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The pull request opens only when the pushed branch holds exactly this tree."
              )
            end
          end
        end

        field :base, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Goes into") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The repository's own first branch")
            end
          end
        end

        field :title, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Title") end
          end
        end

        field :body, :textarea do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "What it says") end
            rows 5

            description fn ->
              dgettext(
                "mishka_gervaz",
                "It tells nobody and closes nothing: an @name or a \"fixes #12\" in it is plain text on GitHub."
              )
            end
          end
        end

        field :issue, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Issue it closes") end
            placeholder "12"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its number or its address. GitHub closes it when the pull request is merged."
              )
            end
          end
        end

        field :draft, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Open it as a draft") end
          end
        end

        field :task, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Coding task") end
            placeholder fn -> "{{steps.task.output.task_id}}" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "With it, the step waits after the yes until the machine that did the work, or a person, pushed the branch."
              )
            end
          end
        end

        field :hours, :number do
          live_errors true
          readonly &AskSetup.looking?/1
          min 1
          max 72

          ui do
            label fn -> dgettext("mishka_gervaz", "Waits for the push, in hours") end
            placeholder fn -> dgettext("mishka_gervaz", "As the site says") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      data_loader do
        relation RepositoryPicker
      end

      events do
        relation RepositoryPickerHandler
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept :*
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :connection, :string, public?: true
    attribute :repository, :string, public?: true
    attribute :branch, :string, public?: true
    attribute :tree, :string, public?: true
    attribute :base, :string, public?: true
    attribute :title, :string, public?: true
    attribute :body, :string, public?: true
    attribute :issue, :string, public?: true
    attribute :draft, :boolean, public?: true, default: true
    attribute :task, :string, public?: true
    attribute :hours, :integer, public?: true, constraints: [min: 1, max: 72]
  end

  @doc "The line under Connection: what the site has instead (`MishkaAutomation.Builder.SetupNeed`), else what it lists."
  @spec connection_line(map()) :: String.t()
  def connection_line(state) do
    SetupNeed.said(state) ||
      dgettext(
        "mishka_gervaz",
        "The site's connections of the kind \"A GitHub token\". Add one in Settings, Connections."
      )
  end

  @doc "The connections the form offers, `{name, name}` (`MishkaAutomation.Coding.Hosts.GitHub.Signed.choices/2`)."
  @spec connections(map()) :: [{String.t(), String.t()}]
  def connections(%{defaults: %{site_id: _site_id, actor: _actor} = defaults}),
    do: Signed.choices(defaults, defaults[:connection])

  def connections(_state), do: []

  @impl SetupForm
  def values(settings) do
    settings = Shapes.to_data(settings)

    @texts
    |> Map.new(&{String.to_existing_atom(&1), settings[&1]})
    |> Map.merge(%{draft: settings["draft"] != false, hours: settings["hours"]})
  end

  @impl SetupForm
  @doc "One op a setting the browser sent, so what it did not send stays."
  def ops(step_id, values, _defaults) do
    for name <- @texts ++ ["draft", "hours"],
        is_map_key(values, name),
        {:ok, kept} <- [setting(name, values[name])],
        do: SetupForm.put(step_id, name, kept)
  end

  defp setting("draft", value), do: {:ok, value in [true, "true", "on"]}

  # What is not a number yet is left as it was saved; the field says so.
  defp setting("hours", value), do: SetupForm.number(value)

  defp setting(_text, value), do: {:ok, text(value)}

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      _written -> value
    end
  end

  defp text(_none), do: nil

  @impl SetupForm
  def picks, do: [:repository]

  @impl SetupForm
  def value_keys, do: ~w(branch tree title body issue task)
end
