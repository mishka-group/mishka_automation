# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.RunLimit do
  @moduledoc """
  The workflow's own time limit for a run (`limits.max_run_seconds`), set where its trigger is
  set up and saved as you type (`MishkaAutomation.Builder.Typed`). Empty or `0` takes the site's
  Automation setting, which also caps a longer one (`MishkaAutomation.Settings.Defaults.run_limit/2`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Typed

  mishka_gervaz do
    form do
      identity do
        name :run_limit
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :max_run_seconds, :number do
          ui do
            label fn -> dgettext("mishka_gervaz", "Time limit for a run (seconds)") end

            description fn state ->
              dgettext(
                "mishka_gervaz",
                "Empty or 0 takes the site's: %{site}. Its own may only be shorter. At most 30 days (2592000).",
                site: state.defaults[:site_limit]
              )
            end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:max_run_seconds]
      manual Typed.Kept

      validate compare(:max_run_seconds,
                 greater_than_or_equal_to: 0,
                 less_than_or_equal_to: 2_592_000
               ),
               message: dgettext_noop("mishka_gervaz", "From 0 (no limit) to 30 days.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :max_run_seconds, :integer, public?: true
  end
end
