# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Core do
  @moduledoc """
  The templates Automation ships itself (`MishkaAutomation.Template`), listed before every
  extension's. None needs a model: each is built only from today's step types, so the gallery is
  never empty and each is a real, tested workflow.

    * `MishkaAutomation.Template.WatchSite`: a schedule, a health check, and a person asked
      when the site is not well;
    * `MishkaAutomation.Template.CallAfterApproval`: by hand, one approval, then an HTTP call
      through the site's connection "The service";
    * `MishkaAutomation.Template.CheckAddresses`: by hand, a health check for each address of a
      list, gathered in one list;
    * `MishkaAutomation.Template.WelcomeEmail`: a person signs up, one email is sent to them;
    * `MishkaAutomation.Template.DailyDigest`: every morning, the day's records read through a
      Library tool, counted and listed in one email, with no AI;
    * `MishkaAutomation.Template.NightlyCveCheck`: every night, an advisory feed asked through
      the site's connection "The advisory feed", and a person told when a package is listed;
    * `MishkaAutomation.Template.SharePost`: a post of the blog goes live, one approval, then a
      message to a channel of the site;
    * `MishkaAutomation.Template.ShareMastodon`: the same, and the message is a post of the site's
      Mastodon account;
    * `MishkaAutomation.Template.CheckReceipts`: a tool answered, the CMS did not verify what it
      changed, and a person is asked to look.
  """

  @doc "The core's template modules, in the gallery's order."
  @spec templates() :: [module()]
  def templates,
    do: [
      MishkaAutomation.Template.WatchSite,
      MishkaAutomation.Template.CallAfterApproval,
      MishkaAutomation.Template.CheckAddresses,
      MishkaAutomation.Template.WelcomeEmail,
      MishkaAutomation.Template.DailyDigest,
      MishkaAutomation.Template.NightlyCveCheck,
      MishkaAutomation.Template.SharePost,
      MishkaAutomation.Template.ShareMastodon,
      MishkaAutomation.Template.CheckReceipts
    ]
end
