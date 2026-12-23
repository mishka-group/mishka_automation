# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.EvalSamples do
  @moduledoc """
  The dev seed's eval suites: Knowledge's, and three made ones of a stand-in that asks no model
  (`stand_ins/2`), so each state of a run can be looked at with no key.

  Knowledge's suite (#242), run after `MishkaAutomation.Dev.Samples` keeps its
  notes: eight more notes of the Site memory a support desk answers from, and a suite of 29
  cases over them and the seed's other notes, each a question in a person's words and the notes
  that may come back (any one of them passes), reading as the seed's master. Its first run is
  asked, so the suite page and Knowledge's "Evals: n of m pass" button have numbers.

  The last five share no word with their notes but a common one ("get", "help", "posts"), the
  questions a person asked of a live Gemini space (#236): they hold that search ranks by meaning
  when the words of a question say little. A case's note is found by its title, or by the start
  of a longer one, so a note a person wrote on the site counts too (the support desk's
  "Our support desk answers in English and Arabic, ..."); a case none of whose notes is on the
  site is not added.

  A note, a suite or a case already there by its title or name is left, so the seed runs again
  safely. A case it writes is a sample (`source` `"samples"`), which a person may change as their own.
  """

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{EvalCase, EvalSuite, KnowledgeNote, Scope}
  alias MishkaAutomation.Knowledge.Eval
  alias MishkaAutomation.Knowledge.Eval.FoundWithin

  @notes [
    {"Refund policy",
     "A refund is paid back within fourteen days of the request. A refund over one hundred dollars needs the owner's approval.",
     ["refunds"]},
    {"Shipping and delivery",
     "Parcels leave the warehouse every Monday and Thursday. Delivery inside the country takes two to four days.",
     ["shipping"]},
    {"Password reset",
     "A person who forgot their password asks for a reset link on the sign-in page. The link works for one hour.",
     ["accounts"]},
    {"Backups",
     "The database is backed up every night at two. Backups are kept for thirty days and a restore is tested once a month.",
     ["operations"]},
    {"Support hours",
     "Support answers chat from nine to six on weekdays. A message sent at the weekend is answered on Monday.",
     ["support"]},
    {"Custom domains",
     "A site connects its own domain with a CNAME record. Its certificate is issued within ten minutes.",
     ["cms", "domains"]},
    {"Invoices and receipts",
     "Every payment sends a receipt by email. An invoice with the company's tax number is made from the billing page.",
     ["billing"]},
    {"Deleting an account",
     "An admin deletes an account from People. Its content stays and moves to the admin who deleted it.",
     ["accounts"]}
  ]

  @cases [
    {"Refund time", "how long does a refund take", "Refund policy"},
    {"Large refunds", "who approves a refund over one hundred dollars", "Refund policy"},
    {"Parcel days", "which days do parcels leave the warehouse", "Shipping and delivery"},
    {"Delivery time", "how many days does delivery take", "Shipping and delivery"},
    {"Forgot password", "I forgot my password", "Password reset"},
    {"Reset link", "how long does the reset link work", "Password reset"},
    {"Backup time", "when is the database backed up", "Backups"},
    {"Backup age", "how long are backups kept", "Backups"},
    {"Chat hours", "what are the support chat hours", "Support hours"},
    {"Weekend message", "a message sent at the weekend", "Support hours"},
    {"Own domain", "connect my own domain", "Custom domains"},
    {"Certificate", "when is the certificate issued", "Custom domains"},
    {"Receipt", "where is my receipt", "Invoices and receipts"},
    {"Tax number", "an invoice with our tax number", "Invoices and receipts"},
    {"Delete account", "how do I delete an account", "Deleting an account"},
    {"Content of a deleted account", "what happens to the content of a deleted account",
     "Deleting an account"},
    {"Team price", "what does the Team plan cost a month", "Pricing table, November"},
    {"Agency sites", "how many sites does the Agency plan allow", "Pricing table, November"},
    {"One install", "one install with many domains", "Multi-site: one install, many domains"},
    {"Site isolation", "can one site read another site's notes",
     "Multi-site: one install, many domains"},
    {"New account links", "a comment with a link from a new account", "Rules for comments"},
    {"Insults", "insults in comments", "Rules for comments"},
    {"Changelog", "cite the changelog in a release post", "Reviewer said: cite the changelog"},
    {"Headings", "house style for a heading", "House style for posts"},
    {"Talk to a person", "when can I talk to a human for help",
     ["Support hours", "Our support desk answers in English and Arabic"]},
    {"Money back time", "how long do I have to get my money back",
     ["refund-rules", "Refund policy"]},
    {"Parcel day", "what day are packages sent",
     ["Shipping and delivery", "Our team ships orders on Monday"]},
    {"Replies under posts", "rules for writing replies under posts",
     ["Rules for comments", "House style for posts"]},
    {"Support languages", "who answers support in other languages",
     ["Our support desk answers in English and Arabic", "Support hours"]}
  ]

  @stand_ins [
    {"Sample: every answer is right",
     "Takes about half a minute: watch it run, stop it, run it again.",
     [
       {"Opening hours", "When are you open?", "We are open from nine to five.", "nine to five"},
       {"Closed days", "Are you open on Sunday?", "No, we are closed on Sunday.", "closed"},
       {"Refund time", "How long does a refund take?", "It takes fourteen days.",
        "fourteen days"},
       {"Large refund", "Who approves a large refund?", "The owner approves it.", "owner"},
       {"Delivery", "How long does delivery take?", "Two to four days.", "two to four"},
       {"Parcel days", "When do parcels leave?", "On Monday and Thursday.", "monday"},
       {"Receipt", "Where is my receipt?", "It is in your email.", "email"},
       {"Password", "I forgot my password.", "Ask for a reset link.", "reset link"},
       {"Own domain", "Can I use my own domain?", "Yes, with a CNAME record.", "cname"},
       {"Languages", "Which languages do you answer in?", "English and Arabic.", "arabic"},
       {"Backups", "How long are backups kept?", "For thirty days.", "thirty days"},
       {"A person", "Can I talk to a person?", "Yes, on weekdays.", "weekdays"}
     ]},
    {"Sample: some answers are wrong",
     "Two do not pass and one gives no result. Run it a second time and one got worse.",
     [
       {"Opening hours", "When are you open?", "We are open from nine to five.", "nine to five"},
       {"Refund time", "How long does a refund take?", "It takes thirty days.", "fourteen days"},
       {"Delivery", "How long does delivery take?", "Two to four days.", "two to four"},
       {"Receipt", "Where is my receipt?", "We do not send one.", "email"},
       {"Own domain", "Can I use my own domain?", "Yes, with a CNAME record.", "cname"},
       {"Languages", "Which languages do you answer in?", "English and Arabic.", "arabic",
        "breaks"},
       {"Backups", "How long are backups kept?", "", "thirty days", "waits"},
       {"A person", "Can I talk to a person?", "Yes, on weekdays.", "weekdays"}
     ]},
    {"Sample: a run that cannot finish",
     "What it asks stops answering at its third case, as a provider that is down.",
     [
       {"1. Opening hours", "When are you open?", "From nine to five.", "nine to five"},
       {"2. Delivery", "How long does delivery take?", "Two to four days.", "two to four"},
       {"3. Refund time", "How long does a refund take?", "", "fourteen days", "stops"},
       {"4. Receipt", "Where is my receipt?", "It is in your email.", "email"}
     ]}
  ]

  @doc "Keeps the notes and the suites on `site_id` as `master`, and asks the first run of each."
  @spec seed(String.t(), map()) :: :ok
  def seed(site_id, master) do
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(site_id)
    titles = notes(site_id, master, memory)
    {:ok, suite} = Eval.suite(site_id)

    suite
    |> Ash.Changeset.for_update(:configure, %{}, tenant: site_id, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:reader_id, suite.reader_id || master.id)
    |> Ash.update!()

    named =
      EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id)
      |> Ash.Query.select([:name])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> MapSet.new(& &1.name)

    for {name, question, title} <- @cases,
        not MapSet.member?(named, name),
        expect = expected(titles, List.wrap(title)),
        expect != [] do
      EvalCase
      |> Ash.Changeset.for_create(
        :add,
        %{
          suite_id: suite.id,
          name: name,
          input: %{"question" => question},
          expect: [FoundWithin.expect(expect, 3)]
        },
        tenant: site_id,
        authorize?: false
      )
      |> sample()
    end

    Eval.ask(site_id, "hand")
    stand_ins(site_id, master)
  end

  # Written as a person writes one, so it can be changed as one, and named a sample.
  defp sample(changeset) do
    changeset
    |> Ash.Changeset.force_change_attribute(:source, "samples")
    |> Ash.create!()
  end

  @doc """
  Makes the three suites of `MishkaAutomation.Dev.EvalStandIn` on `site_id`, each once, and asks its
  first run: one that passes slowly enough to be stopped, one below its bar, and one whose run stops.
  They run only by hand, so no night runs them again.
  """
  @spec stand_ins(String.t(), map()) :: :ok
  def stand_ins(site_id, master) do
    there =
      EvalSuite
      |> Ash.Query.filter(kind == :made)
      |> Ash.Query.select([:name])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> MapSet.new(& &1.name)

    for {name, proves, cases} <- @stand_ins, name not in there do
      suite =
        EvalSuite
        |> Ash.Changeset.for_create(
          :master_make,
          %{
            site_id: site_id,
            subject: "samples.stand_in",
            name: name,
            proves: proves,
            runs_on: :hand
          },
          actor: master
        )
        |> Ash.create!()

      Enum.each(cases, &stand_in(&1, suite))
      {:ok, _asked} = Scope.update(suite, :ask, master)
    end

    :ok
  end

  defp stand_in({name, question, answer, text}, suite),
    do: stand_in({name, question, answer, text, "answers"}, suite)

  defp stand_in({name, question, answer, text, does}, suite) do
    EvalCase
    |> Ash.Changeset.for_create(
      :add,
      %{
        suite_id: suite.id,
        name: name,
        input: %{"question" => question, "answer" => answer, "does" => does},
        expect: [%{"check" => "samples.says", "options" => %{"text" => text}}]
      },
      tenant: suite.site_id,
      authorize?: false
    )
    |> sample()
  end

  # The notes of `titles` on the site, each by its title or the start of a longer one.
  defp expected(notes, titles) do
    for title <- titles,
        {kept, %{id: note_id}} <- notes,
        is_binary(kept) and (kept == title or String.starts_with?(kept, title)),
        uniq: true,
        do: %{"note_id" => note_id}
  end

  defp notes(site_id, master, memory) do
    there =
      KnowledgeNote
      |> Ash.Query.select([:id, :title])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.title, &1})

    Enum.reduce(@notes, there, fn {title, text, tags}, kept ->
      Map.put_new_lazy(kept, title, fn ->
        [
          memory_id: memory.id,
          title: title,
          text: text,
          tags: tags,
          summary: text,
          actor: master,
          tenant: site_id
        ]
        |> Generator.knowledge_note()
        |> Generator.generate()
      end)
    end)
  end
end
