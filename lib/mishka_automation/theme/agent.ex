# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Agent do
  @moduledoc """
  The five tools an agent copies a theme with (`MishkaAutomation.Theme`, #215), the generic actions
  behind `themes.export`, `themes.compare`, `themes.import`, `themes.publish` and `themes.undo`
  (`MishkaAutomation.Hooks.HubTools`).

  No policy here: each reads and writes the site's rows as the person the agent acts for, through
  the CMS's own actions, so what that person may not do is left out, blocked or refused by name.

  `:read_export` and `:read_compare` start with `read_`, so a read-only key may call them. `:read_compare`
  and `:bring` take a bundle, or read it themselves from the site `from_site` names
  (`MishkaAutomation.Theme.Source`). The hub
  asks a person first for `:publish` and `:undo` whatever the site sets
  (`MishkaAutomation.Hooks.HubDefaultRules`), on a card that names every change
  (`MishkaAutomation.Hooks.ThemeCards`). A script step reaches none of them (`expose? false`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [AshLua.Resource]

  alias MishkaAutomation.Resources.Actions.ThemeCopy

  lua do
    expose? false
  end

  actions do
    action :read_export, :map do
      description "The theme of this site as one bundle: its stylesheets, JavaScript hooks, components, layouts, error page, head code, redirects, translations and pages, every link by name. Give the answer's bundle to themes.compare and themes.import on the other site, as it is. Its left_out names what stayed and why, its media the files the other site needs in its Media under the same names. A large theme is exported in pieces, with after."

      argument :parts, {:array, :string},
        constraints: [max_length: 50, items: [max_length: 120]],
        description: "Only these parts, such as layouts and components; every part when left out."

      argument :names, {:array, :string},
        constraints: [max_length: 500, items: [max_length: 500]],
        description:
          "Only the rows of these names; of a redirect its from_path, of a translation its language."

      argument :whole, :boolean,
        allow_nil?: false,
        default: false,
        description:
          "True answers a theme bigger than an agent reads well, up to what one call takes: for a program that hands the bundle on without a model reading it."

      argument :after, :string,
        constraints: [allow_empty?: true, trim?: false, max_length: 1_000],
        description:
          "For a large theme, piece by piece: \"\" for the first piece, then each answer's next, until next is null. Give each piece to themes.import with the import_id of the one before."

      run {ThemeCopy, step: :export}
    end

    action :read_compare, :map do
      description "What the bundle of themes.export, or the theme of from_site, would change on this site, and nothing is written: each item to create, to update with the fields that differ, or blocked with why; the names that are the same; the components it calls that this site lacks; and the settings it was made with beside this site's."

      argument :bundle, :map,
        description:
          "The bundle themes.export answered on the other site, as it is; none with from_site."

      argument :from_site, :string,
        constraints: [max_length: 255],
        description:
          "In place of a bundle: the site to read the theme from, by its id or host, on this same CMS. Only a master's key names one. Nothing of the theme passes through you."

      argument :parts, {:array, :string},
        constraints: [max_length: 50, items: [max_length: 120]],
        description: "With from_site: only these parts, as themes.export takes them."

      argument :names, {:array, :string},
        constraints: [max_length: 500, items: [max_length: 500]],
        description: "With from_site: only the rows of these names, as themes.export takes them."

      run {ThemeCopy, step: :compare}
    end

    action :bring, :map do
      description "Checks the bundle of themes.export, or the theme of from_site, as themes.compare does and holds it for this site; nothing is on the site until themes.publish. Answers import_id, null when nothing differs. One blocked item refuses all of it, unless leave_blocked is true."

      argument :bundle, :map,
        description:
          "The bundle themes.export answered on the other site, as it is; none with from_site."

      argument :from_site, :string,
        constraints: [max_length: 255],
        description:
          "In place of a bundle: the site to read the theme from, by its id or host, on this same CMS. Only a master's key names one. Nothing of the theme passes through you."

      argument :parts, {:array, :string},
        constraints: [max_length: 50, items: [max_length: 120]],
        description: "With from_site: only these parts, as themes.export takes them."

      argument :names, {:array, :string},
        constraints: [max_length: 500, items: [max_length: 500]],
        description: "With from_site: only the rows of these names, as themes.export takes them."

      argument :import_id, :uuid,
        description:
          "An import of yours that is not published yet: the answer's new import_id holds that one and this bundle, in its place."

      argument :leave_blocked, :boolean,
        allow_nil?: false,
        default: false,
        description: "True imports the rest and leaves out the items that cannot be written here."

      run {ThemeCopy, step: :bring}
    end

    action :publish, :map do
      description "Writes an import of themes.import on this site, all of it in one step or nothing. A person approves it first, on a card that names every change. Refused, naming them, when something was changed on the site since the import."

      argument :import_id, :uuid,
        allow_nil?: false,
        description: "The import_id themes.import gave."

      run {ThemeCopy, step: :publish}
    end

    action :undo, :map do
      description "Takes a published import back, all of it in one step or nothing: what it made is removed, what it changed is as it was. A person approves it first. Refused, naming them, when something it wrote was changed since."

      argument :import_id, :uuid,
        allow_nil?: false,
        description: "The import_id themes.import gave."

      run {ThemeCopy, step: :undo}
    end
  end
end
