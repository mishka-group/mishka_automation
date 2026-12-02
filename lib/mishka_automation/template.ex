# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template do
  @moduledoc """
  A ready workflow a person starts from on the Templates page (#34): its name, the group and
  source its card shows, the questions it asks, what it needs, and the draft it makes from the
  answers. The core's are in `MishkaAutomation.Templates.Core`; an extension adds its own on
  `"automation:templates"` (`MishkaAutomation.Plugins`, kind `:templates`), the way it adds a
  step type:

      defmodule MyExtension.Templates.SharePost do
        @behaviour MishkaAutomation.Template
        use Gettext, backend: MishkaCmsCore.Gettext

        @impl true
        def key, do: "my_extension.share_post"
        @impl true
        def label, do: gettext("Share a published post")
        @impl true
        def summary, do: gettext("When a post goes live, sends it to your channels after one approval.")
        @impl true
        def settings, do: MyExtension.Templates.SharePost.Questions
        @impl true
        def group, do: gettext("Content")
        @impl true
        def source, do: gettext("My extension")
        @impl true
        def icon, do: "send"
        @impl true
        def tint, do: :lavender
        @impl true
        def needs, do: [%{kind: :connection, name: "Telegram", help: gettext("To post in your channel"), connection_kind: "bearer"}]
        @impl true
        def sample_input, do: %{"post" => "A sample post"}
        @impl true
        def draft(answers), do: %{"meta" => …, "trigger" => …, "groups" => …, "steps" => …}
      end

  `settings/0` is the guarded_struct of its questions, or nil for a template that asks none. Every
  field has a default, so a card's steps are drawn from `draft/1` of the defaults. Its fields are
  drawn as one gervaz form (`MishkaAutomation.Templates.AnswersForm`) the way a step's settings
  are: an optional `setup_keys/1`, given `%{site_id:, actor:}`, names the keys itself, so a
  question offers the site's people or connections (`MishkaAutomation.Templates.Questions`).

  `draft/1` is given the built answers and returns the Builder's draft
  (`MishkaAutomation.Workflow.Draft`) with the answers put where they belong: who answers its
  cards, the address it calls. It never holds a secret: a step that signs in names a connection
  by its name, and `needs/0` lists that name, so the page asks the person to connect it.

  A need is `%{kind: :connection, name:, help:, connection_kind:}` (connected when the site has a
  `MishkaAutomation.Connection` of that name) or `%{kind: :extension, app:, name:, help:}`
  (connected when that OTP application is loaded).
  """

  @typedoc "The colour of a card's tile."
  @type tint :: :blue | :green | :lavender | :peach

  @typedoc "Something a template needs before its workflow runs for real."
  @type need ::
          %{kind: :connection, name: String.t(), help: String.t(), connection_kind: String.t()}
          | %{kind: :extension, app: atom(), name: String.t(), help: String.t()}

  @doc "Its key, unique among templates; an extension's starts with its name and a dot."
  @callback key() :: String.t()
  @doc "Its name, the card's title and the new workflow's name."
  @callback label() :: String.t()
  @doc "What it does, in a sentence or two: the card's text and the new workflow's description."
  @callback summary() :: String.t()
  @doc "The guarded_struct of its questions, or nil when it asks none."
  @callback settings() :: module() | nil
  @doc "The group its card sits in, a chip of the gallery."
  @callback group() :: String.t()
  @doc "Who adds it: the extension or area, the chip on its card."
  @callback source() :: String.t()
  @doc "A design icon (`MishkaAutomationWeb.Design.Icons`)."
  @callback icon() :: String.t()
  @doc "The tint of its tile."
  @callback tint() :: tint()
  @doc "What it needs: connections of the site and installed extensions."
  @callback needs() :: [need()]
  @doc "The input of its one sandbox try."
  @callback sample_input() :: map()
  @doc "The draft it makes, given the built answers (nil when it asks none)."
  @callback draft(answers :: struct() | nil) :: map()
  @doc "The keys of its questions form, given `%{site_id:, actor:}`."
  @callback setup_keys(context :: map()) :: [keyword()]

  @optional_callbacks setup_keys: 1

  @doc "The tints a template may have."
  @spec tints() :: [tint()]
  def tints, do: [:blue, :green, :lavender, :peach]
end
