# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.EvalSamples do
  @moduledoc """
  The dev seed's Knowledge eval suite (#242), run after `MishkaAutomation.Dev.Samples` keeps its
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

  A note or a case already there by its title or name is left, so the seed runs again safely.
  """

  require Ash.Query

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.{EvalCase, KnowledgeNote}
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

  @doc "Keeps the notes and the suite on `site_id` as `master`, and asks its first run."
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
      |> Ash.create!()
    end

    Eval.ask(site_id, "hand")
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
