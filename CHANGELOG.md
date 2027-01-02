# Changelog

## 0.0.1

- Initial version
- An answer to the chat message that started a run goes out by itself from level 2 on, as text in the same room and
  thread. "Bots: reply in the chat that asked" on the page of a chat has it wait for a person or never go, a room can be
  stricter, and an answer waits when it has a link out of the site, a button, or more than whoever asked may read. The
  log of the chat says for whom it waits. Every other step that writes still asks.
- A bot whose card waits for a person still answers others: a run that waits takes none of its runs at once. Answered while
  the bot is busy, the run goes on in its turn, before what came later.
- A run that a chat message started reads for whoever wrote it: a guest gets what a visitor of the site may read, a linked
  person in a private chat what they may read themselves. It had read as the workflow's owner.
- A decision card arrives in the own chat of each person it asks, once they linked their account, and is answered there:
  with a button, with a reason, with the words or the choice a question wants. The site, a workflow and the person can turn
  it off. It says what is asked, what runs after a yes and how the text begins; keys, addresses and links that leave the
  site stay in the admin. A card that changed or ended does so in the chat too. What an agent wants to change is said to the
  person it acts as alone, with the key or sign-in that asks; any other chat reads that an agent asks, and about what
  kind of record.
- A yes given in a chat lets through the step that asked and no other. A card in the admin also lists what the steps
  after it change; the chat does not show that, so each of them asks with its own card.
- A bot with a schedule keeps its hour on the clock of its site, and moves with it when the site's time zone changes.
- "Who can do what here" on the page of a chat says who may write to a bot, and for how many days the messages are
  kept. On Discord a rule can go by a role people have on the server.
- The last step of connecting a chat picks the team of each room on the spot.
- "Autonomy levels" counts the bots of each level beside the workflows.
- "New suite" on Evals makes a suite of one bot: each case is a message, answered with the bot's own rules, tools, model
  and level, with nothing changed and nobody asked. It runs again once the bot, a tool or a rule of it changed.
- A bot can be kept to memories you pick under "What it may use": its searches then look in those alone. An agent step's
  own searches keep to the memories its workflow names too, as its Knowledge steps do.
- A signal wakes a bot. "Add a signal" on its page takes one the site knows or a new name. What the signal brings is in
  its mailbox as data, the same event wakes it once, and its limits, pause and quiet hours hold as for any wake.
- A bot, and a step, with a model of its own can name the one that answers when that model is down. One that did not pass
  Safety is left out and said so.
- "Codes that wait" on the page of a chat lists the link codes that still work and ends one. A code can be for whoever has
  it, for as many uses as you say: they sign in on the site and get a code of their own. The code of one person can go by
  email.
- A chat room is a source of Knowledge: what people mark with "keep", the pages behind the links they post, or every
  message the bot hears. The bot tells the room first, nothing older is kept, and "Forget me" deletes the notes too.
- Two people who edit one bot, one team or one room of a chat keep what each changed, and the second is told about a field
  both did.
- "Channels" in the log of the Control room says what a chat did not take and when it refuses the account of the site.
- A connection that a channel of the site sends with is called a chat channel in the list of connections.
- One person and one room of a chat start only so much in a day. Over it nothing runs, and the chat hears so once.
- A room of a chat has the team of bots or the one bot that lives there. A message there wakes the bot, or the lead of
  the team, once, and the answer goes out under it as the room allows: by itself, after a person looked, or not at all.
- The first answer of a bot in a chat says that an AI writes it, how to reach a person and how to be forgotten. "Talk to a
  person" silences it for whoever asked until a person gives the talk back. "Forget me" deletes what they wrote, and says
  what stays.
- A bot is told what was said before in the same talk. An answer of a bot that waits for a person is in the log of the
  chat.
- "Rooms" on the page of a team shows who may do what on each chat platform. A rule set there is set for all rooms of
  the team on it, with Undo, and the team can rest on one platform alone.
- An item that is not a team's job goes to another team with its thread, or is closed with the person's own words to
  whoever wrote it, or without a word.
- "Sent" in the mailbox of a team shows what went out to a chat and what the chat did not take, which a person sends
  again there.
- The card of a team shows its project, its bots and what each does now, and what it did today. The page of a team says
  who spends its budget, and the page of a bot what part of it is its own.
- "Pause the team" can be undone, and the settings of a team and of a bot say when changes are not saved.
- "Share a published post" sends the post to up to three channels or chats after one approval. One that refuses it keeps
  it from none of the others.
- The tile "Bots" says how many archived bots it leaves out.
- A master who looks at one site makes a bot or a team there with nobody picked under "Who answers for it", and answers
  for it themselves; the site reads "A master". Somebody of the site still gives none to a master.
- A bot of a team hands parts of an item to others of it and answers once they are back. The team says how deep a part
  goes, and what happens after three wakes with no answer; the mailbox shows each part under the item it is of.
- A bot has its own schedule, and a team quiet hours in which no schedule wakes it.
- The step "Give to a team" puts work in the mailbox of a team of bots and waits for its answer.
- A new bot and a new team start from a template: one that sorts, watches or sums up, a newsroom, a support desk. An
  extension adds its own on `"automation:bots:templates"`.
- A bot has a policy for each of its tools: it runs alone, asks a person first, or is never used. A tool is given by a
  person who may use it, with why, and taken away with Undo. A bot may now be given tools that write.
- A guest of a chat gets no tool that changes something, and reads only what a visitor of the site may. What a chat
  asks for asks a person first before it changes anything.
- A reply of a bot can wait for a person, who sends it, changes it or drops it.
- A bot and a team ask for their next level with the evidence of their wakes, and are lowered at once with why. None of
  the bots of a team works above it.
- "A rule to keep" in "Talk to it": each later wake is told it, for the whole team when the bot is in one. An answer in a
  bot's place can keep one too.
- Teams of bots: a few bots with one mailbox, one budget and a lead, on a page of their own. A person holds a team with
  why; a held team, and one whose budget is spent, starts nothing and loses no mail. "Bots on duty" on the Overview
  and the teams on the live map are real.
- The mailbox of a team: answer in a bot's place, give an item to another bot, put it away, close it or open it
  again. A bot stays silent in a talk a person took over until it is given back or 24 hours pass.
- A bot has a cap for the answers of a day to one guest and in one room of a chat. Over a cap a chat hears one fixed
  sentence, and no model is asked. The same reason twice is one wake.
- A budget can be for a team of bots.
- A decision's card tells a text with HTML in words only when the HTML parser, asked to write what it read, writes the very
  same text. Any other text is shown as it is written.
- A text from outside that is no HTML reaches a model as it was typed: `Map<K, V>`, `x <y`, an address in `<...>`, a block of
  code. Of HTML the parser says what a page shows; where a comment or a tag never ends, one sentence says that the rest is
  left out, and so does one for a page over a limit. Nothing of it is read by a regular expression any more.
- The assistant of the workflow editor leaves whole workflows (#446). What a change leaves is judged before it lands: the
  start is joined to the first group, a new group with no step is left out, and a pipe to a group with no step is refused
  with a sentence that says what is missing. The same holds for an agent you connect. A new step may leave its group out.
- A start that no pipe leaves is marked "Starts here" on the step a run begins at, and the Audit says so, with "Join
  them".
- A site has its own categories for its skills beside Writing, Engineering and Support (#435).
  - In New skill and in a new version the category is a searched list. Type a name that is not there and its last row
    adds it with the skill.
  - "Manage categories" on the Library's Skills orders, hides, renames and deletes them. A category with skills asks where
    they go, and moves them in the same step. The three that come with Automation can be hidden, not deleted.
  - A master's category on All sites is for every site. No site sees what another one added.
  - A plugin's skill brings the category it names. Before, one with a category of its own was left out.
  - `mix mishka_automation.skill.import` asks where a skill of an unknown category goes, and does not fail for it.
  - An agent reads the categories with `automation:skill_category:for_site` and adds one under the rules of writing a skill.
  - A developer sets how long a name may be and how many a site adds: `config :mishka_automation,
    MishkaAutomation.Skills.Categories, name_length: 40, most: 30`.
- People are named by their name in every people picker and filter: two of one name on a site are "Name" and
  "Name (2)", and a master also reads where another of the name is. The search still finds a person by address.
- People: the Project box lists the projects a person may see.
- "Run now" of a paused workflow says before the press that it starts nothing, with "Turn it on" for who may, and the
  box of a refused save is small and stands apart from the fields, in every form.
- The menu has **Projects** under People, and the Workflows page has a button to it beside the one People has.
- A role picked under "Add people" of a project is gone after its drawer was closed with Discard.
- The Overview says what it counts: today's share is of the runs that ended, as the pulse's is, a spend under a dollar
  reads as Fuel writes it and not "$0", each day's name stands under its bars, and the card of the bots no longer says
  that there are none.
- A note shows a list inside a list with its spaces.
- Another port of the site's host is another server: the Audit no longer says such a step calls the site itself.
- Library: "Asks first" no longer lists a tool only a person runs, and the line above says how many of the listed
  sources offer a tool.
- A template that starts at level 1 says why, and what would let it start at level 2.
- New workflow opened on "Start empty" or "Describe it" puts the focus in that way's field.
- The builder's links to other pages load them at once, with no error in the log, and a model the catalog does not
  know is looked up without a warning.
- Checks and learning has four tabs under its loop: Checks, Findings, Lessons and Prompts (#420). Each tab, filter and open
  drawer is in the address, so a link opens the same thing and the browser's Back goes one step back. Only the tab you
  see is read.
  - A check's drawer shows the newest findings of that check, and a pack's drawer shows its checks and its workflows by
    name. "See all its findings" opens the tab Findings with the check, the pack or the workflow named as a chip; its ×
    takes that filter alone away.
  - Findings have the views Fixed and Ended: what was repaired, and what a person let through or whose run ended. New,
    Known, Fixed and Ended make up All. A finding's drawer leads to its check, its pack, its workflow, its step and its run.
  - A check that two packs ask keeps its own name, and what it finds counts for it in both. Its address stays the same
    when it gets another name.
  - A card of a pack says how many findings of a check are new, or that they are all known. "Lessons proposed" counts as
    waiting only what the tab Lessons lists under "Waiting for a yes".
  - An open prompt version is in the address too, so Back closes it and a link opens it.
  - An empty list says which view and which filter is empty, with a button to the next place to look. An address that
    names a check, a pack, a workflow or a run that is not there says so.
  - "Needs you now" stands under the loop: new findings that keep runs waiting, lessons that wait for a yes, prompts that
    came through shadow, and checks that need a look, each a press from where you settle it. The tabs say how much waits
    in them.
  - "Checks that need a look" names the checks that people overrule often, that give no answer, that say yes and no of the
    same work, that are slow or costly, and that never fail. Each says why, and what you can do.
  - You can set one check of a pack for your site, a plugin's too: use it from Strict only, or let it only write down what
    it finds. It asks why, keeps it beside the check, and can be taken back. A security check needs a second person.
  - A pack follows the rule of its checks: a second person agrees, on a card in Decisions, before a pack that holds a
    security check is switched off or such a check leaves it. The Audit says before publishing when a step no longer runs
    the security checks of a pack, and what a version changed names the pack.
  - A pack and a check show their last 30 days: how often they were asked, failed first, were repaired in the same run, were
    let pass by a person or gave no answer, and the time and money of it.
  - A finding says in which round its step repaired it, with what the check said in each round. "Make it an example" puts
    its run among those that wait to be read on its workflow's eval set.
  - Findings are searched by what was said, and "+ Check", "+ Workflow" and "+ Pack" keep the list to one of them. A
    finding leads to all that was found in its run. With many packs there is a box to find a pack or a check, and nine
    are drawn at a time.
  - A plugin's section joins one of the tabs or has a tab of its own, and `"checks:sections"` is handed the tabs too.
  - The learning loop shows last week under each of its numbers. Below it stands whether the work got better: how many
    checked steps passed at the first try, this week and last, with what was repaired and which lessons were retired.
  - Lessons are searched by their words, and "+ Workflow", "+ Step" and "Got worse" keep the list to some of them. The
    place a lesson reaches is picked from a list that says what each place is.
  - A lesson leads to its note in Knowledge and to the runs that read it, and the note's page leads back to the lesson.
  - "What the checks cost and caught" adds up the last 30 days: how often checks were asked, failed first, were repaired in
    the same run or let through by a person, and what it cost, with judges and trials on examples beside it.
  - A lesson and a prompt version show how far they came: seen, proposed, tried on the examples, compared with today, a
    person's yes, watched. A lesson that was not tried says why, with a button to make the first examples.
  - Under the prompt versions stands what a change is tried on: the examples and where they came from, the runs that wait
    to be read, and what evals cost this month. A judge's rule that only warns leads to where more answers are marked.
  - An example of a workflow that fails leads to what could fix it: the lessons of the step, its prompt versions and what
    its checks found.
  - An agent reads the checks over the MCP hub: `checks.packs`, `checks.findings`, `checks.finding`, `checks.week`,
    `lessons.active` (what a step, a workflow, a repository or a project reads now) and `lessons.read`, in the new group `checks`. With `lessons.propose` it proposes a lesson, which waits for a person. Approving
    a lesson, marking a finding as known and weakening a check stay a person's.
- A source of Knowledge whose address nobody answers is read again after 10 minutes, then 30, then 60, and then at its next
  time; its row says when ("could not be read, tries again at 05:20"). Before, it waited for the next night. A robots.txt that
  could not be read is called that, no longer a site that does not allow it, and a page that answers 503 is not taken as gone.
- What Knowledge captures is cleaned before it is kept, with no model (#432). Capture has six steps now, the new one is Clean.
  - Where a site offers its page as Markdown, that is read in place of the page.
  - Lines of a menu, a banner or a licence, what stands on most pages of a source, and broken and repeated lines are left
    out. The note's page lists them under "Left out" with the reason, and "Keep this one" brings one back.
  - A source leaves out error pages, sign-in pages, lists of links and pages with next to no words, and its row says how
    many and why. Of one you capture yourself the question "Where does it belong?" says so.
  - A page that looks like a note you may read says so before you place it: keep both, put its text in the other note, or
    skip it.
  - A piece of under about 60 letters joins the one beside it, and the same words in two notes of one memory are one piece.
    A search shows it once and says "Also in" with the other note.
  - A note says its language and the day its page bears. In a pasted chat message "tomorrow" has its date beside it.
  - "Clean what is here" in a memory's window does the same for the pages and files it holds already: it says what would
    change before it starts, keeps each note's text from before as a version, and has Undo.
  - An extension adds its own cleaner on `"knowledge:cleaners"` (`docs/knowledge-plugins.md`).
  - A site that runs Automation already needs its migrations: new columns on the notes' versions, items and pieces.
- Markdown is read by MDEx on every server. Its fast native parser is a dependency of its own now, which
  `mix mishka_automation.install` adds. **A site that has Automation already adds the line `{:mdex_native, "~> 0.5"}` to its
  dependencies.** Without it the pure Elixir one reads the same, slower, and the server says so in its log as it starts.
- A page's nesting, size and attributes are limited by the parser's own limits. Of a link, a file or a crawl's first page over a
  limit Knowledge says which one ("This page is nested too deeply to be read."), a crawl counts any other as failed, and a
  check that reads such a text has no result.
- Settings, Limits has "Largest web page to read": 1000 KB as shipped (1 MB), 500 to 5000, for each site. A page over it says its
  size, the limit and the setting, with the way there for who may change it.
- "Every image has alt text" reads an image however its tag is written (`<IMG>` too).
- A coding agent is told the approved lessons with its task (#422), as AI steps are: those of its step, its workflow, its
  repository, its project and the site. The step "Coding agent" has the switch "Read approved lessons", on as shipped. The
  page of the task lists them, and a retired one is not sent any more.
  - A lesson that came from work on a repository can be approved for "This repository": only coding agents that work on it
    in that project are told it.
  - Settings, Limits has "Letters of lessons a step reads" (3,000 as shipped). The nearest lessons are read first, and the
    step's log names what was left out. Before, the newest twenty were read however long they were.
  - A plugin may drop or reorder the lessons before they are read (`"automation:lessons:pick"`).
- What was repaired becomes a lesson (#423). When a check of a coding agent's work failed and passed after a fix round, a model
  reads what was wrong and what mended it, and may write one short lesson. It waits for a person, as every lesson does.
  - Settings, Models has the job **Lesson writer**. With no model of its own, the one of "Fast and cheap" writes. The night's
    proposals ask the same job. A site with no model at all is proposed the check's own words the second time.
  - Settings, Limits has "Writing lessons may spend at most a month": $2 as shipped, and 0 switches it off.
  - The same mistake again is added to the lesson there is, and nobody is asked twice. After a person dismissed a lesson it
    takes three more repairs.
  - A lesson may take the place of another: once it is approved, the old one is retired. Undo brings it back.
  - The card says when the work had read words from outside the site.
  - A plugin may leave out a repaired check or add its own before the writer reads it (`"automation:lessons:evidence"`).
- A lesson that an agent or a workflow writes, rewrites or brings back always waits for a person.
- Repositories of the same name on two code hosts no longer share their lessons.
- Automation runs on mishka_cms_core 0.0.11-alpha.5 and mishka_cms_builder 0.0.6-alpha.4. What an admin sees of it:
  - A coding agent follows skills of the Library: pick them in the step "Coding agent", or in "New task" when no
    workflow is picked. Claude Code, Codex and OpenCode get the live version with their task and read its other
    files when they need them. A task keeps its version to the end, and its page names it. Before, only AI steps
    took skills.
  - The Audit says when a step names a skill that is not on the site or has no live version, and holds the publish.
    Before, the run failed at that step.
  - A skill that is turned off is no more picked for a step. A step that names one runs without its rules, and now its
    list and the Audit say so, for AI steps and the Coding agent alike.
  - The card of a step on the canvas names its skills.
  - A run knows which of its values somebody outside the site wrote: a webhook, a sent form, a visitor's comment, an
    issue, a page it read. Its page and the card in Decisions say so, with who wrote it when that is known ("This step
    read words from outside the site: Nina, through "Read an issue""), and the next workflow it starts knows it too. A
    label out of a list, a yes or no, a number and a date are clean again.
  - A step that sends such words on, or does with them what cannot be taken back, asks a person first at every level, and its
    card says why. "I read it, go on" on the card lets the rest of that run go by its level. An agent with tools that read
    such words asks before each tool that changes something or reaches outside, whatever the tool's rule, and when they
    started the run it reads only what a signed-out visitor of the site may.
  - A bot holds to the same: a message of a chat, and a signal or a workflow that brings such words, start its work with
    them. An answer in the chat that asked still goes out by itself inside that chat's rules. "I read it, go on" holds for a
    chat too, and what a trusted webhook sent stays the site's own when a signal or "Give to a team" hands it to a bot.
  - What counts is where such words go. A call that only reads asks a person first when they choose its address, and the
    card shows that address. With the host written in the step and the words in its path or query it runs, and it stays
    with that host: an address that moved to another site fails the step. A tool of an outside server that reads asks when
    it is handed such words, and "Links resolve" opens only links of the site and of the hosts the workflow names.
  - An email with such words that goes only to people of this site goes by the level, and says which part was written
    outside. Settings, Limits, has a switch to ask there too. Such words are shown as text, with no live link, on a card, in
    the bell and in the mail.
  - A coding task that was handed such words runs in the strict sandbox. An event no extension described counts as from
    outside.
  - A connection or a webhook that checks a signature can be trusted by a person who manages it: its words then count as
    the site's own, and only a step that cannot be taken back still asks. The button is in the connection's "Danger zone"
    and beside the webhook in Triggers; changing where it leads, or how it is checked, takes the trust away. The Audit
    names a workflow that starts by one.
  - A note of Knowledge remembers that its text came from outside: a link, a page of a source, or a run that read such
    words. A run or an agent that finds it asks as if it had read them itself.
  - The Guard tab of a step says what words from outside change for it: that it asks at every level, what would let it run
    alone, or why its level still decides.
  - "Check a web address" is only written down in the sandbox, as every web request is, unless its step is set to run for
    real there. The run's log says when a person read the words from outside and let the run go on, and the Audit names the
    steps that will ask because of such words.
  - A code block in a text from outside reaches the model as it was written, with its markup.
  - The Audit says when a step gives words from outside to an agent with tools, and when a workflow that runs in memory would
    send them on.
  - Classify and Extract read words from outside by themselves with more care: an answer that does not fit is asked for once
    more and then a person looks at it. Extract can hold a list to the answers you name. What a visitor of the page does not
    see (hidden markup, comments, letters with no width) reaches no model, and a key in the text does not either.
  - Escape in the "Roll back" box of the editor's History closes that box alone, as Cancel does, and asks first once a
    note is typed. Before, the whole of History closed. It needs the mishka_cms_builder after 0.0.6-alpha.4.
  - Each search for people finds them by the words of their name or address ("lena fischer"): who is told, who answers,
    who is asked instead, an alert, a budget, a role, the owner of a workflow. Before, some searched the address alone.
  - A loop set to fail the run after its last round says so on the canvas and in the Outline: "Redo, at most 3 runs,
    then fails". Before, only its card in the group's panel did.
  - A step's Logs, the run line under the canvas and a note's "Read by" name a run by its number, as the Runs page does
    ("run #75,865"). Before, they showed the first characters of its id, the same ones for runs of one hour.
  - "Put a value where you type" and "Value from a step" offer each input the workflow declares by its name
    (`input.title`).
  - "Remove this start" takes a start's group away with it when nothing but the start is in it, also when a line leaves it:
    the empty group stopped the publish. The Audit names a start as the canvas does ("Start 2" has no step to start at.).
  - Windows that lost what was typed ask "Discard your changes?" first: "Use for a job", "Test it" of a channel, "Try its
    form" of a step, "Try" of a tool, "Where does it belong?" of a capture, "Run this case on another model", and a
    project's People.
  - So do the workflow editor's windows: "Try in the sandbox", "Publish", "+ Condition", "+ Loop", "Rename", "Connect",
    "Save as a template", the forms of the Step and Group tabs, "Lower the level" and the note of a roll back.
  - The Audit counts what stops a publish, such as a missing connection or the first try, as "to fix" and no more as a
    warning. "Saved" and History tell the time on the site's own clock.
  - The numbers beside Workflows, Decisions and Bots are shown to who reads all they count. They and those of the band
    "Master view" and of the site switch move on an open page, at most once a second.
  - Capture takes sound recordings (mp3, m4a, wav, ogg) beside video.
  - "Seen by a page" of a receipt is said also when the page was open on another server of the site.
  - On a phone the page of one thing has its back arrow in the bar, in the menu button's place.
  - A workflow that answers "before create" of a page is asked also when a master makes the page.
  - An agent or a step that makes or changes a page, a layout, a component or a redirect visitors see asks a person first,
    whatever the Library says. One that is not active, and the words of a draft, are changed at once.
  - A person's agents are signed out each time that person's password is changed, set, reset or removed, whoever does it.
- The assistant in the page editor asks first where your site says so. A rule "Ask first" on what it uses made it refuse;
  now its talk shows the question with Yes and No, the same card stands in Decisions, and it goes on after the yes.
  Another person who edits the page reads who it waits for. After a no, or 12 hours without an answer, it leaves that
  part alone and says so.
- Agents that wait for their model no longer hold up a site's other work. They count under a limit of their own, "Model calls
  at once on this site" (20 unless set, Settings, Limits), and "Steps at once" counts only the steps that do work. Before,
  four agents that were thinking stopped every other run of their site.
- A master sets "Model calls at once on each server" (50 unless set) in Limits on All sites, with the number advised for
  that server's database beside it.
- A call to a model of an OpenAI compatible provider, or to a model `llm_db` does not know, no longer reads the whole
  model catalog twice to match the provider's address. On a busy server that slowed every other run (#417).
- After a deploy the agents begin again one after another, so pages and other runs stay fast, and a model's answer gets more
  time to end before the server stops.
- The Turns tab says "Turn 3: waiting for the model, 12 s" while an agent's model is asked. When a deploy or a lost server cut
  the call, the turn says "asked again", the run's log says it may have been paid, and the Cost tab has a line for it.
- The Control room says how many model calls are out now of the site's limit, and how long the next one waits when the
  servers are full.
- The assistant in the page editor places pictures of your media library, with the alt text and sizes kept there, and the
  components of your site, and makes new parts in your own colours. When two or three pictures fit it shows them small and
  you pick one; when none fits it says so and opens the media library. Who may pick a picture from the editor's Assets
  sheet by hand gets it from the assistant too, also without the permission for the library.
  An address of a picture nobody gave is refused. An agent connected to the site finds both with `media.find` and
  `components.find`. Before, the assistant could place no picture and copied a component's markup.
- The page assistant's answers are easier to read: one line for the new look of a part, no ids, and the media library is
  offered only when no picture was found. A picture it places loads the file that fits its place, not always the widest.
- Knowledge reads a note's Markdown as GitHub does: a title with a line under it, a quote, indented code, a dividing line,
  a small table (`| - |`) and "# Learn C#" are read right, and a text a page or a table brings in is never taken for a
  heading or a list. A CSV file may separate by semicolons beside commas in quotes and may end its lines as old Macs do.
  A page's nested lists and its lists of terms keep every item.
- "Every image has alt text" and "Links resolve" leave out what is written as code.
- The pages say plainly what each level does and what opens the next one. In New workflow, and in a new coding task,
  levels 3 and 4 say "Opens after 30 runs at level 2, the last 20 all good. Then a person says yes.", in the numbers of the
  site's own rule. Each card has an example, and a help under them tells what a good run is. Level 3 says that today it
  asks as level 2 does. Before, the closed cards said "Needs evidence first".
- "Change the rule" on Autonomy levels opens the site's rule in a drawer on that page, with the workflows that have their
  own rule under it. A change of it, and of any plugin's settings, is a line of the activity log with what changed.
  - It refuses more runs in a row than runs, in the same words as a workflow's own rule. Before, it saved them and went by
    the smaller number without a word.
  - Each change of a site's rule is in the level history too, under Rule, with who made it and the numbers before and
    after. Hosts run `mix ash.codegen` and `mix ash.migrate`: a line of the history may have no level now.
- A workflow's Trust tab says over how many days its runs must spread and since when none may have failed, and has the help
  "What is a good run, and who says yes?", in the words of New workflow.
- The level history says an easier rule as a sentence: "Easier than the site's rule: it may ask after 5 runs (site: 10)".
- A workflow may have its own rule to go up and to drop, on its Trust tab: the runs before it may ask, the last ones in a
  row, and the failed or held runs that lower it. It wins over the site's. A publisher sets one as strict as the site's or
  stricter; an easier number takes a master or the site's owner, a reason, and a workflow that is not failing. The level
  history keeps each change. Hosts run `mix ash.codegen` and `mix ash.migrate` for a new column.
- Lowering or raising a level, a level that drops by itself, and the memory switch keep what the editor saved at the same
  moment. Before, the draft went back to what it was when the page had read it.
- "Raise anyway" on a workflow's Trust tab: a master or the site's owner raises it one level before its rule is met,
  with a reason and an end day (7 days unless you pick another, 3 months at most). The window says first what is missing
  and how many of its steps then run alone, those that only steer the run or write to the log too, and the message after
  it has Undo. Before, this was only in the panel of a request somebody had sent.
- A workflow made from a template goes to the project named like the template's group, else to General, as the New
  workflow window picks it, and the Use window says in which project the draft is made. "Set up step by step", the try of
  a step type and a channel's first workflow pick the same one. Before, they took the first project by name.
- Two projects of one name from before a site refused that read "General" and "General (2)" in every picker, also in a
  template's Project and a new memory's, and in the question and the message of a move.
- The page of an archived workflow says who archived it, when and why, that nothing starts it and that its runs are kept,
  with Restore beside it, as a paused one does. Before, it said "Archived" only.
- The question before an archive speaks of the runs that are kept only when there are some. Before, it said "Its 0 runs
  are kept".
- A raise says how long it holds, "until the end of 4 Jan 2027", under the level on the Trust tab and in the level's
  history, where every reason is there in full. Before, the day was in the message after the raise only.
  A level raised for a while keeps its own end when a second raise over it ends, or when the workflow is lowered to it
  or drops to it by itself. Before, the workflow then stayed at that level with no end.
- An earlier version published again keeps the level its workflow has now. Before, it brought back the level it was once
  published at, higher or lower, and the history did not say so.
- A builder opened again shows the workflow's level as it is now, also in "Level for this group". Its code no more has the
  workflow's level, which is changed on the Trust tab alone. Before, it showed the level it was first opened at.
- A workflow that is failing now can't be raised, not with a reason and not by approving its request: "It is failing now.
  Fix it first."
- The question before a raise and the line of its end date name the level the workflow goes back to. Before, they said
  "until someone looks at it again", which nobody has to do.
- A lowered level holds for runs already started: from their next step on they ask as the lower level says, also when the
  level drops by itself. Raising it changes no run that is going, and a run that waits its turn takes the level its
  workflow has when it starts.
- The Level drawer of the builder says what the engine does with each kind of step at its level, as the Trust tab does.
  Before, it had a list of its own, which said other things about payments and deletes.
- "Who answers its cards" is in a workflow's Settings too, so its people can be changed after it is made: search and pick
  up to 20 people of the site, or take out somebody who left. The change is one of the draft: it counts from the next
  publish, which the field and the page say, and a published version keeps its people. The builder open elsewhere takes
  the new people at once, as one step to undo. Before, they could be changed only in the Code view.
- The Publish window says "Changes its settings" and Compare "Its settings" when any setting of a workflow changed, as its
  Versions do. Before, they named its limits and inputs, also when only who answers its cards had changed.
- "Who answers its cards" offers only people who can open Decisions, in a workflow's Settings, in the New workflow window
  and in a step's Setup, and "Who approves its tools" of an agent step too. Settings and the New workflow window refuse
  anybody else. Somebody named who loses that access stays named, and the field says so and how many they are; the
  Audit warns of an approval or a question that names only such people. Before, every account of the site could be
  picked, and a card that asked only such a person waited until somebody else answered.
- Settings that move a workflow to another project are saved as any others: the form holds no changes after it. Before,
  it still said "Changes not saved" and the next link asked whether to leave.
- "Version" on a workflow's page tells when its live version was published and whether the draft has changes. Before, it
  told when the workflow itself was last changed, so raising its level read as a new version.
- The Workflows list shows the newest first and says how it is sorted: "Sort by" Created, Last changed, Name or Needs you
  first, with a button beside it that turns the order round, and each row says when it was created or last changed. Before,
  failing workflows always came first, nothing on the page said so, and one you had just made could be on the second page.
- "Changed 3 hr. ago" is when a person or an agent changed the workflow. Before, what the engine writes on it, such as runs
  that wait or a level that drops by itself, counted as a change too.
- An approval, a question or a tool that asks first, whose step names nobody, asks the people picked under "Who answers
  its cards" as the workflow was made. The step's Setup says so with their names, the workflow's page, the Audit and a
  publish agree, and they hear of a new version when you tell them. A step that names its own people keeps them, and a
  published version asks the people it was published with. Before, the picked people were asked by no step, and a publish
  was refused.
- A webhook takes an event sent as a form too, the other content type GitHub offers. Before, the run started with the
  event as one long text, and every workflow made for GitHub ended with "nothing to do".
- "Try it" of "First review of a pull request" and "Write release notes" reads a small sample change, or a sample release
  with three commits, so each step shows what it would do. Before, the calls to GitHub were only written down, and the
  steps after them had nothing to read.
- "Create the workflow" in a template's setup makes the workflow also when its try ended with a warning. Before, the button
  ran the try once more, each time it was pressed, and "Try the not-well path" was not offered there.
- A template's setup says how a repository is written, "owner/name", when it is not. Before, it said only that this is not
  written the way it should be.
- "Connect it" in the Audit: a step whose connection the site does not have opens the connection form there and then, with
  its name and kind filled in, for a site admin and a master, and the Audit reads itself again once it is made. Before, it
  spoke of the settings with no way there, and "Fix" asked the assistant, which cannot make one.
- When a template's question is refused, in its setup or in the Use window, the page goes to the first refused one and
  puts the cursor there, also under "More options". Before, it stayed at the first question, so a refused one further down
  was not seen.
- A try of a workflow made from a template opens with the template's own sample, all of it, and with the answers given in
  the setup: a GitHub template tries with the repository you named, so its steps run instead of saying that the call is
  about another one. Another start picked fills the values of that start.
- A value of a run's input typed as a JSON object or list is sent as one. Before, one added by hand was sent as text. One
  that is no valid JSON is refused with what is wrong in it.
- In the sandbox, a GitHub step whose sample names an issue the repository does not have goes on with a sample answer and
  says so. "Read the new issue" goes on with a closed one, and says that a real run would check nothing there.
- The Audit names a value a webhook may not bring only when a step another start reaches too reads it. A step that only the
  webhook reaches was written for what the webhook brings, and the workflow's inputs would ask the other starts for it.
- Decisions shows your own cards first also to somebody who sees every card of the site, and among them the urgent ones.
  A card is your own when it was given to you, or when it names you, a role or a permission you hold. Before, only a card
  given to you was, so somebody else's urgent card could stand before yours.
- A new template, "Check new issues first": a site looks at each new or edited issue and pull request of a GitHub
  repository before a coding agent hears of it. Each person and the whole repository have so many checks a day, one small
  model call sorts the rest, and a person says yes before an agent gets one or before one is closed with the admin's
  own sentence.
- An approval or a question can be urgent, in its step's Setup. Its card stands before the others you may answer, the
  card, the list, the bell and the email say "Urgent", and Decisions shows the urgent ones alone.
- The Audit says no more that a signal starts its own workflow for ever when a person's yes stands before it.
- With one workflow open in two tabs, the Assistant's box goes with the draft at once: the tab that takes it can ask, and
  the other says why it can't. A page that only watches is refused before a model is asked, the Audit's Fix too; before,
  such a message was answered, paid for, and changed nothing.
- The Assistant tab of the page editor and of the workflow editor has the look of its design: who answers and with which
  model, how many revisions the talk made, "Advanced settings" that name the model and lead who may to where it is set,
  your words in a violet bubble with the element or the step they are about, and each answer in a card with its revision,
  what it changed and Restore. Ready starters fill the box, for a page and for a workflow. On a phone and on a screen
  lower than 640 pixels the head takes one row, so the talk keeps the room; a laptop's window has all of it.
- The assistant's box says how many letters a message has from 3,600 on and how many are too many over 4,000, with all of
  your text still there; before, the end of a longer text was cut without a word.
- A starter pressed right after typing is written after what you typed; before, the text went.
- Fix in the Audit hands a finding nobody has a fix for to the assistant, in both editors: it opens the Assistant tab and
  works there.
- A captured spreadsheet whose cell holds several lines stays one table: the lines of such a cell stand on one. Before,
  the row broke off there and the rest of the table was read as text.
- A table of a note keeps a cell with a pipe in it as one cell: `\|` is read as `|`, also inside code, and a table that
  Capture writes comes back with each cell as it was. Before, such a row had one cell more than its head.
- A template's card says what it needs as a sentence: "Needs a model key", "Needs the connection "GitHub"".
- "Add an address" on a site that has a server of its own says "Another server of your own", and that server's page has
  "Add another server".
- A file that Capture refused is taken off the form, its reason stays under the field, and leaving the page asks nothing
  about it.
- The line of a schedule's cron says its time zone by the name people call it by.
- A decision card that shows what the run or a step handed on calls a record by its title or name alone. Its id is
  behind "Show all".
- A decision card of another site than the picked one, opened from a link, says whose it is and whose list stands beside
  it.
- The search in an MCP's list of tools shows the tools called by the typed words before those that only mention them.
- A default, a help text or an example with braces, such as `{}` or `{{input.email}}`, is drawn as it is in a form, and
  the log has no warning about it. Before, the braces were lost or each draw wrote a warning.
- What a step received leaves out what is empty inside a value too, such as the help and the choices nobody gave a field
  of an Extract step. "Show as JSON" still holds it all.
- "Workflow" above the cards of Decisions offers an archived workflow only while the open tab shows a card of it, and
  says "(archived)". Two workflows of one name are told apart there and in the picker of a budget: by their project, or
  by a number in one project.
- A site may add more than one server of its own, one for chat and another for speech: "Add a provider" keeps offering
  "Add an address". The second has a name, which follows its address until you type one, and a page of its own, and each
  counts its own calls and costs though both serve a model of the same name.
- "Remove this provider" takes a server you added away again, on its page. It asks first. While a job, a step of a
  workflow or Knowledge uses it, it stays, and the page says what uses it. What it cost stays in Budgets and its key in
  Connections.
- A model that you added and that a step of a workflow names is not removed either: the page names the workflows.
- "Delete" of a project says what goes with it for good: its coding tasks, notes, archived notes, memories made for it,
  sources that capture by themselves, saved templates and lines of the log, each only where there is one. Before, they
  went without a word. A project with a coding task at work, or one that waits for a person, is not deleted: the refusal
  names the task, and a person stops it first.
- A deleted project or memory closes the cards of the open share requests that go with it. Before, they stayed in
  Decisions with nothing behind them.
- A time on a page stands without its time zone's technical name: every page is on its site's clock. Where the zone
  itself is what you read, as at a schedule, it has the name people call it by.
- An address typed as "A picture it looks at" of an AI step is refused under its field and holds the publish, in the words
  every run refused it with. A value of the run stays free.
- An approval sent back with "Ask for changes" says that it waits for a person again, on the workflow's page, on the
  run's page and in the Builder, until the run comes back to it. Before, the workflow's page said "Done".
- A template's card, its panel and its trigger say when it starts in the same words: "Every night", "Every Monday".
- A decision card says a text with HTML in words, without its tags, each link's and picture's address behind its words,
  and names the record by its title. Its id and the text as it is written are in the details. A text with a script, a
  style or a tag that is not known is said as it is written, so a yes hides nothing.
- A master on the page of one workflow, run, card, coding task, machine, bot, suite, MCP, key, server, note, skill,
  connection, provider or person who picks another site in the top bar comes to that site's list, with a line that says
  whose the record was. Before, the page said that it was deleted. Opened from a link with another site picked, the page
  says which site is looked at and where to pick another.
- "New task" on Coding agents and "Add a case" of a suite say when the site, or the picked project, has no connection to
  GitHub yet, with the way to Settings, Connections. The line under Connection says whether there is none, one that is
  used by itself, or more to pick from. Before, an empty field read "The only one of this site".
- A template whose job has no model on the site is set up with one that has: Default is picked already when it can do the
  work, else the first job that can, and "Leave it, a model comes later" stands last. A template that looks at pictures
  offers only jobs whose model reads them, and says so when there is none.
- An AI step whose request the provider turned down, or that a budget stopped for good, is not tried again on a site of
  any language. Before, only a site in English knew it: every other one tried the step again.
- A run and an answer of the assistant that a budget, a provider's cap or a group's budget stopped link it on a site of
  any language, and an example tried while a budget is spent is not counted as a wrong one. Before, only a site in
  English had the links.
- A server of your own that writes out speech and has no chat is added without a sentence that reads as a failure: the
  window says that it is added, that it gives no list of its models where that is so, and where to pick its model. A
  refused key and a server that does not answer stay errors.
- "Model for voice notes" offers the models you added to a server of your own, but those that are off or passed the test
  of a chat. Any other id is still taken as it is typed.
- "New task" on Coding agents asks for a role in its project that may start runs, as starting a workflow there does. The
  window offers only those projects. A site's owner and a master make a task in any project, as before.
- The same role is asked to give a task to an agent, to run it again, to run its checks again and to let its machine push
  again. Who has no such role does not see those buttons. Stopping a task, freeing it and taking it over ask for no role.
- "Discard your changes?" is asked for the browser's Back and Forward, for a link and for closing the tab over an open
  window or drawer whose form holds changes too, as the window's Escape and close button ask it. Discard closes the window
  and takes the step, Keep editing leaves it open as it was.
- Five smaller forms ask "Discard your changes?" too when what was typed would be lost: the prices of a model, a check
  made from a wrong run, a run's mark with its note, the reason for going live anyway on the page of a workflow and of a
  skill, and "Lower the level" of several workflows.
- A site has one clock, its own time zone in the CMS' settings: every "today", the day and the month of a budget, the
  bars of a day and every time on the pages are told on it, two sites on two clocks at once. A master on All sites reads
  the zone set for all sites. With a CMS that keeps no time zone for a site yet, the zone of "Defaults for triggers" is it.
- A schedule and "Defaults for triggers" say "Same as the site" and may name a zone of their own. A schedule on "Same as
  the site" moves at once when the site names another zone, and so does a knowledge source that captures by itself.
- On the day the clock changes, "Today" of the budgets counts all 23 or 25 hours. Before, the last hour of the long day
  was left out, and a zone whose clock skips midnight had no "Today" that day.
- "Discard your changes?" is asked for the browser's Back and Forward too, and for a link or a tab pressed right after the
  last key, wherever a page of Automation asks. It now also asks before you leave a typed answer in Decisions, a
  capture in Knowledge, a chat account's keys, a workflow's memory cap and limits, and the settings of Knowledge, memory
  runs and MCPs without sign-in. Back is held with a mishka_cms_builder that knows `data-forms`.
- The number of waiting cards beside a person's name on People and the list "Has to answer" on their page hold what they
  can answer or end. A line under the list says how many more they can only read. The tile "Cards waiting" counts every
  open card of the site, and says so.
- The Sharing tab of a note says who did each step, "Only me" too, and a move is a line of its own that names both
  memories to whoever may read them, also when a yes to a share request moved the note.
- A tool of the hub that answers a note's text says it is data, as `knowledge.search` does. A note that waits for a
  person is told by its title and state, without its text. `automation:knowledge_item:list` with `include: ["pieces"]`
  answers instead of failing.
- Coding agents have a suite on Evals: a case is a small task on a repository, tried by the agent of a paired machine in
  its sandbox. It is solved when the site's own checks pass and the agent changed only what the case names; the result
  shows the checks, the fix rounds, the files, the time and the cost, with a link to the task. Nothing is pushed.
- A machine whose model has no known price gets work once a person types the price in its settings, or says that the model
  costs nothing. The limit in dollars is kept with that price, and the page says whose number it is.
- An agent keeps a note in its own person's notebook without asking, as long as only the tool's own default would ask:
  a rule of the site, of the MCP or of the key still asks, and so does a shared memory. The note names the agent and its
  key, and waits for one look of its person: no search finds it before. A note they said yes to on its card is kept at
  once, with no second question.
- When such a note has to be asked about and its person cannot open Decisions, no card opens that nobody could answer:
  the agent is told so, and what an admin can change.
- The Sharing tab of a note says who asked and why beside each answer, and every line has its time. "Move" offers "My
  notebook" to a person who has none yet.
- "Add a note" always offers "My notebook": a person who had none yet could only pick a shared place. The first note saved
  in it makes it. When a saved note asks to be shared wider, the message says so, where to, and who decides.
- The Sharing tab of a note tells every answer with who, when and why: one that was undone, one whose look-again date
  came, each Undo, and who took a request back. Before, an Undo wiped the answer and its reason.
- The card of an agent's call says under its title who asks: the key or the sign-in it came with and the person it acts
  as, on Decisions, the Overview, a person's page and in the drawers, with a link to the key for who may open it. The title
  alone names the agent by its own word, which any agent may choose, short and in quotes. The bell and the emails begin
  with the key, "Key prices (“Claude Code”) wants to …", and name no agent to who may not read the card; nobody gets two
  for one card.
- A card names the app of the agent that asked, where several agents share a key: before, one that named none was called by
  the name another had given. One that names none is said by its key alone.
- The Publish window of the builder names what its button waits for. The question before a task without a repository is
  stopped speaks of no branch.
- A card that ended with no answer shows itself and its reason when it is opened, or ends while it is open, on a wide
  screen as on a phone; in the list of ended cards each says its own reason.
- A waiting question ends with the key or the sign-in that asked it, when that is revoked, and says
  so on the card: only the client that asked can fetch the answer, so a yes would have run nothing.
  One whose key ran out by its date ends when a person opens it or says yes. An answer given before
  stands, and the questions of a machine that is unpaired and may be paired again wait on.
- An agent you trust may change what is live without asking first: one switch on the Rules tab of its key, "May change
  what is live without asking", off until staff of the site turn it on with why. A badge on the key and a line in
  Activity show it. To publish something, to take it off the site or to delete it still asks, and so does every rule of
  the site. A key that only reads, by its own Read only or its MCP's, has no such switch and loses it.
- What an extension's rule asks for is said apart for what a call sets and for what the record is: marking a comment as
  spam asks first, the words of what is spam already do not. Pages, cards and the Audit say both.
- Needs ash 3.43.0 and ash_json_api 1.9.0, with their safety fixes. A caller without an account is refused a person's own
  rows and a project's, as before.
- A note that a workflow keeps and that waits for a person says so: in the step's output (`waits`, `said`, `note_id`), on
  the run's page with its card, in the builder before it is published, and in the answer an agent or a script gets.
- The card for keeping or sharing a note shows the note: its text, its memory and who will find it, as the person who
  decides may read it. A yes is for the text it showed: when the note changed meanwhile, the card shows the new text and
  asks again.
- The runner of the coding agents, 0.0.1, is a download for Linux on x86_64 and arm64 that needs no Elixir, with
  checksums. "Pair a machine" shows how to download, check, pair and start it, and the page of a machine with an older
  runner how to get the new one. `mishka-runner version` says which one it is, and the runner names the
  package when the computer lacks OpenSSL or certificates.
- A machine gets no task on a site where Automation is not set up or is turned off, and its page says so: its agent would
  find no tools there and only spend money. The guide "A machine from nothing" says what the site needs first and how to
  keep the runner running after a restart of the computer.
- "New task" starts with a project that a paired machine works for, and says of a project without one that its task would
  wait, before it is made. A task that a runner takes by itself says so, or what keeps the runner from it; only the work
  of a person's own agent "waits to be pulled".
- The windows of the builder, "Publish" first, always show their buttons: what does not fit scrolls between the head and
  the foot, on a small screen and a phone too.
- The card of an agent's call says to each reader what they may open: whoever could answer it reads all of it, anyone else
  that an agent's card waits, for whom, with which tool and who answers, on every page, by the hub's tools, in the
  bell and by email. What changed since it was asked is told while it is open, and not on an ended card.
- The card of an agent that wants to keep or change a note in its person's own notebook is that person's: they read it
  and say yes. Anyone else who could answer it reads that an agent wants to, and may end it.
- A card about a person's own note that they have not asked to share is on nobody else's list and in no number of
  theirs: only its owner can do something with it.
- In Decisions, the cards a person can only end stand after all the others. The card of an agent's call about a person's
  own notebook names that person alone under "Who may answer". Those they can only read, such as the call of a master's
  agent, come after them. The menu, Overview, the Control room and People count the waiting cards alike.
- An Undo of an approval, and a No, leave a note where a person moved it since, so neither lets more people read it.
  The card of a note says how long an answer can be taken back, and who would read the note: "everyone on this site".
- A card that asks to share a note says to each reader what they may read: whoever decides reads its title and text on
  the card until they have decided, anyone else that a note asks and where to. A person's own note asks by that person's
  own hand alone: when an agent or a workflow wants it to go wider it stays theirs, and the bell tells them once how to
  ask. A card whose note is gone can only be closed. Hosts run `mix ash.codegen` and `mix ash.migrate` for a new column.
- Undo of an answer about a note is for the newest answer. An older one, whose note was asked about again since, stays as it
  is and says so.
- Decisions puts the card that ends soonest first among those that end by themselves, before and next follow the same
  order, and a line above the list says it.
- A script an agent runs on the MCP hub that calls a tool of a wrong or closed name ends with the sentence a direct call
  gets, and the name as written, in place of "attempt to call a nil value". A tool that asks a person first is told with
  the call that reaches it.
- The waiting cards of an agent end by themselves when the person it acts for can no longer use the hub, with one line in
  Activity, and the agent reads why. Hosts run `mix ash.codegen` and `mix ash.migrate` for a new column and index.
- An archived workflow's page rests every button that would start or change something, with the reason on hover, and the
  actions behind them refuse too: its triggers, settings, level, budget and kept memory stay as they are until it is
  restored. A budget it has can still be deleted on Trust and budgets.
- A decision card that waits since before titles said names is titled with its tool's name on the Decisions page.
- Settings, Connections keeps the health in sight on a laptop: a narrower table leaves out other values
  instead of cutting it.
- What it costs to embed a site counts the titles and headings that are sent too, and says about how much and at most.
- The "New workflow" form and the trigger form ask a schedule its day and its time and say its next three starts, as the
  builder does.
- A run's Input and output are names and values, a person by their name, with the JSON behind "Show as JSON".
- What keeps a workflow from being published because its model failed Safety links to Safety.
- A step says its own stricter words in its Setup too, and its type by name on the canvas, never "http".
- The Audit names a setting left empty by the words over its field: "Who answers its cards is required."
- Search by meaning works with OpenCode's key with nothing more to set: a provider that embeds at another address of its
  own host is used there. For one not known, "Address for search by meaning" stands under More beside its address; it
  must be on the same host, since a key goes only to the host it was given for. Settings, Knowledge offers the
  models the provider itself names, at its price, and with no provider that can, it names the connected ones and says why.
- Two people who have the same settings open no longer write over each other: the settings of a workflow, a suite, a
  machine, a client and an outside server's limits, a budget, a trigger, an example, a connection, a project, an MCP and a
  source keep what each of them changed. What both changed is saved by nobody until the second has seen the other's value
  and saves again.
- The settings of a whole site are kept the same way, line by line: the limits, the rules of decision cards, the trigger
  defaults, long results, a provider's limits, the jobs of the models, the ceilings of open MCPs and the judge. Only the
  lines a person changed are saved.
- Settings, Knowledge says of a model for embeddings without a model provider that it embeds nothing now, since when, and
  where to pick one, not that none is picked "yet" beside its name. "Pick another model" comes first when the model in
  use does not work.
- The Settings tab of a workflow, the settings of a connection and the window of a budget say at once who saved them while
  you had words in them that are not saved; with nothing typed they follow what was saved.
- A new budget for something that has one already says what that one is and saves nothing until it is saved again, so nobody
  loses the budget somebody else set meanwhile.
- When two people changed the same field of a connection, the second is told the other's value, and of a secret only that
  another one was saved. The message after a save names a project or connection as it is called now.
- People finds a person by the words of their name in any order, also when the name is read from the address.
- A version says one number of steps: the condition of a pipe is no longer counted as a step added.
- A new name or description of a published workflow holds at once and no longer asks for a publish.
- A key typed into the headers of a "Call a web address" step is never taken into a draft, by the step's form, a paste, an
  import, a template or an agent: the field says to save it as a connection, and the rest of the form is kept.
- Comparing two versions names the people, memories, models and machines a field points at, and its limits, in words; how
  a draft was made (from which template, how it was started) is no change of it.
- The plain pipe beside a condition or one answer of a step reads "Otherwise" on the canvas without being chosen.
- A decision card names a record by its title, not only by its id, when the person who looks may read it, and leaves out
  the numbers a record keeps for itself. A card about a change says what the record holds now each time it is opened.
- "Reminders and end times" says before the save whose defaults it sets: one site's, or every site's for a master on
  All sites.
- Giving a card to somebody else says they get it "in the admin and by email" when the site sends cards by email too.
- The suite of an archived workflow is read only and says why: no case is added or changed until the workflow is
  restored.
- On the MCP hub an open MCP counts "by anyone, no key needed", "New access key" counts an MCP's tools as its own page
  does, and "last used" stays after the key that was used is revoked.
- A decision card reminds its people three times at most, each time later than before, then is quiet until it ends.
  "Remind at most" beside "Remind the people after" makes it once or 5 times. A person gets one reminder in that time,
  by email too, however many cards wait; it then says how many ("12 decisions wait for you") and opens the deck. A card
  given to somebody else reminds that person too, from the start.
- A reminder in the bell stays true: a person has one unread reminder of a site, it says how many decisions wait now, and
  it goes once they are answered, by whomever.
- A call of a model provider that fails is one line in the server's log: the provider, the model, the site, the status
  and the kind of failure.
- A connected server that stays down is asked less and less often, once an hour at the longest, and its page says when
  it is asked next. "Check now" still asks at once, and so does a call of one of its tools once the server's own time to
  try again has passed: a server that is back is used at once.
- A log line names the kind of a failure and the ids to find it by, the line of a failed background job too. The whole
  error of a job stays in its own row.
- On a case of a workflow's suite "A verifier" can be picked: it runs something real, such as opening every link of what a
  step wrote, and decides whether the case passed.
- A live workflow whose changes are not published has "Publish" on its own page too: it lists what changed since the live
  version and what is still open, each with its button. A paused one stays paused.
- In the builder's publish window the button waits while something above it comes first, and the checklist names a model
  that did not pass Safety with where another is picked, instead of "Some steps still need something".
- A step whose job has a second model that did not pass Safety says "If it fails: the step stops", with why and the way to
  Safety, not "fallback".
- Pages say names in words. A step, a tool, a rule of "Never allowed" and a permission of the CMS show what they are
  ("Destroy: anything in Blog"), and the code stands small beside them or in a hint: in the Library, the autonomy
  levels, the MCP hub, People, Settings, Templates and Evals.
- A step the run did not take says where the run went instead, or that its condition was not met.
- An archived workflow no longer reads "live" beside "Archived", and the toast after a template is set up names the new
  workflow.
- When Knowledge's embedding model can't be asked, the page says how many pieces wait for it, with the way to its
  settings.
- Settings shows no number beside "Chat channels" while there is none, and says plainly that a platform comes with its
  plugin.
- A decision card that somebody answers in another window says who answered it and what, before the next card opens.
- The short text of a card about a page keeps the words of its pictures and paragraphs apart.
- "Failed today" on the Overview says beside today's failures how many workflows still fail, on a phone too, where it
  was named "Failing".
- "Any client" that signs in with the browser is given the hub's address to add, not a command that opens no browser.
- With no workflow the Overview says so under "Lanes that need you first" on a phone too, where nothing stood there.
- A card whose own words name nothing of the run shows what it asks about: what the step before it handed on, by name,
  with "Show all" for a long text. The page of the run shows it too.
- A card before a coding agent's step says its workflow, its reason and what comes next, as every card does. It stood
  there with its question alone.
- A pairing code that is refused says every reason it can have, and that the key must act as the person the machine
  belongs to. The window names that person before, and changes to "Paired" by itself once the code is used.
- The connect lines of a new hub key never hold the key: one line sets it without the shell's history.
- An agent finds the coding task a person names by its title, on a site with any number of tasks and workflows.
- A machine that a person's agent serves says when it last called, not that the agent is open, and its page says the
  same as its settings of what happens when it is off.
- An agent that told no turns and no cost is said to have told none, not "0 turns, $0.00", and an empty value of a
  coding task shows as `null`.
- A run that waits for a coding agent names the task, and "Answered lately" names the workflow of a coding task's card.
- A card that asks about one tool, an agent's or a workflow's, shows the tool's key small under its title.
- The hub's address card says how to give an agent a key when the setup is shown "With a key", where its second step
  still told to sign in.
- A workflow whose tool or connection is missing tells of its last run without "Healthy", since the banner above says
  that its starts wait.
- The Workflows list's Project filter says "173 active". The Projects page shows that number too, with the
  archived ones beside it: "53" and "170 archived". Before, it added them up.
- The key of a step type in the Library wraps to a second line, and shows whole on hover.
- "Rotate the key" shows the new key in the window a new key has: where it goes, for each agent, and how long the old one
  still works.
- A refused call through the MCP hub is kept under the tool's own name, as an answered one is.
- A tool's page names each permission it needs and each input in words, the key small beside it, and "Where it is used"
  lists the bots that may call it. "Asked a person" over its calls counts each call a person was asked about, however it
  ended, and "Waiting" can be pressed.
- "Who has ..." says each person's site to a master on All sites, and opens the rest of a long list, searched and by the
  page. Who may not give the permission sees the people and who can give it. Taking somebody's last permission says so.
- A job's second model that did not pass Safety is left out: no run asks it, in what is live too, and the run's line
  says so when the first one refuses or fails. The publish goes on with a warning in its window and the Audit; only a
  step's own model or a job's first one stops it. A site that wants it stopped picks "Stop publishing until it is
  replaced" under its jobs in Settings, Models and providers.
- What a failure stops is read whole in the list of suites, over two lines where its column is narrow.
- "Try a model" and the night of Evals say from what to what they may cost before a person types.
- What holds a publish stands in the builder's Audit, counted and with where to mend it: a step whose model failed
  Safety, one whose type is turned off, and examples that stop the draft or did not check it yet. A model that failed
  Safety is in the to-do list of the workflow's page too. An email that nobody it names could get is not published; one
  whose reader is known only when it runs is, and what is live goes on.
- Settings, "Who may use it" has the window "Who has ...": it lists the people who can open Automation, or use its API,
  and gives or takes the permission. Owners, masters and the reader themselves keep it, each with why. Who may not change
  it sees the people and the reason, and no link leads to a page of the CMS that would refuse them.
- The effort and the fallback of a job without a model cannot be changed before a model is picked, and the row says so.
  They were taken and dropped with "saved" before.
- A call through the MCP hub names the person or the bot it acts as, where it said "nobody". The made-up address of a
  bot's account is shown nowhere.
- A model that did not pass Safety says in Settings what that stops, with the way to its Safety suite: nobody
  publishes a workflow whose step asks that job for it first until the model passes or another one is picked.
- A site has no two projects of one name: a new one or a rename to a name that is taken is refused with a sentence. Two
  from before are told apart in every list and picker, "General (2)", and so are their memories.
- A card about a tool says the tool's name in its title, as the Library does; the key stands below.
- "Open to agents" on the hub keeps the name of an archived workflow, marked Archived. One deleted for good leaves the
  list, with what agents were given of it.
- After a yes to a card, the toast says when the run waits because one of Automation's own tools was turned off, and
  when the step asks again because the record changed. The review card of an agent's step says an outside tool's new
  words too, once they change while it waits.
- "Evals" on the Bots page says "Not built yet" on the button.
- The log says who answered a card on its step's line, and "Done by: A person" keeps that line. A card that ended with
  no answer stays the engine's.
- "How one step is put together" in the Library shows a step of a workflow the person may change in the builder.
- An installed plugin has a short name in Settings, with its own description below. The step pipeline
  names a hook's plugin the same way, and no word of it breaks in the middle.
- What a chat told is deleted at night once it is older than its account keeps it. The nightly job was refused on every
  site, so nothing had been deleted.
- A bot whose model did not pass Safety, its own or the first of its job, is refused with the reason under
  its Model field. A change of a bot's level reaches the workflow it runs as.
- A workflow starts from "A chat message": pick a room of a chat, or every room of an account, and the words it begins
  with. A run that a chat started asks a person before every step that writes.
- "Send a message to a channel" and an alert write to a room of a chat. The messages of a room go out in their order.
  One that the chat did not take is tried again for a day, and one that may have arrived is sent again only by a person.
- The page of a chat platform shows its numbers, its rooms with a form for each, and the messages as they pass, with
  why one was refused and "Send them again". A pause takes a reason, a disconnect needs one, and the rooms of a
  disconnected account are kept for 30 days.
- The practice chat sends its last request once more, also with a wrong signature, and can answer that it does not
  know the bot any more.
- Telegram: connect the bot of the site, hear private messages, commands and, when you choose so, every message of a
  group, and write there with buttons. "Send a Telegram message" is its own step. A site can switch it off under
  Settings, Plugins. In a development site the practice chat plays Telegram, so no account is needed to try it.
- Slack: connect an app of the site from a manifest that is ready to paste, hear mentions, direct messages and buttons,
  and answer in the thread that asked. "Send a Slack message" is its own step. A site can switch it off, and in a
  development site the practice chat plays it.
- Discord: connect an application of the site, hear `/ask`, `/link`, `/person`, `/forget`, "Give to the team" on a message and buttons, and
  answer in the channel or under the message that was given. "Send a Discord message" is its own step. A code that is
  sent with `/link` is seen by nobody else, so it links on the server too. A site can switch it off, and in a
  development site the practice chat plays it.
- A person of a chat links their account of the site with a code, made on the page of the platform for one person and
  one use. The rules there say who may start a workflow from a chat and who may answer a decision. "Unlink" ends it.
- A room of a chat can show the decision cards of the site. A linked person approves or rejects one there, with the
  rights they have in the admin, and the message says how the card ended. A risky action is answered in the admin only.
- The template "Share a published post on Mastodon": one approval, then one post, through a connection of the site.
- "Which event" puts "A blog post is published (any way)" first among a post's events, and the event of its Publish
  button says that it hears the button alone.
- A card that was given to somebody tells each reader their own side of it: the giver whom they gave it to, the receiver
  who gave it to them, everybody else both names, with the note that came with it. Only the giver, a master or a holder
  of all of Automation takes it back, no longer the person it was given to.
- Decisions lists the cards that wait in four groups, each as they came: given to the reader, waited for right now (a
  call through the MCP hub, a coding agent, a caller the run has not answered), ending at a time, and with no end. The
  Overview and a person's page list them the same way, and a card that comes in never takes the open one's place.
- The Library counts the workflows of a tool and of a step type as their own pages do: a template's try and the workflow
  a bot keeps for itself are in neither count.
- A call of an outside server's tool with a missing, an unknown or a wrong argument is refused at once with its name,
  and nobody is asked about it. A workflow's step that hands a tool what it refuses fails with why, and asks nobody.
- A workflow's card about an outside server's tool says the server's new words too, once they change while it waits.
  After a yes to a tool that its server lists no more, the toast says what the run waits for.
- "Add a server" starts an API on a sign-in that an API can have, and says under the sign-in what the picked one means.
- Whoever let an outside server's tool run on its own is told when it asks first again, a master too.
- Turning a thing on again takes away the toast that said it is off, with its Undo: a tool, a step type, a skill, a
  workflow, a connection, a provider, a model, a plugin, a pack of checks, a server or an MCP of
  the hub, a server of the CMS that takes memory runs and Automation itself.
- The refusal of a classify step's labels says that "What it means" is required.
- "Set up step by step" in the templates' Use window takes the focus to the panel, which stands under the gallery on a
  narrow page.
- A select with an empty choice of its own, such as "Any source", no longer has "Select..." beside it.
- The page of an unpaired machine says what does each of its steps now, and offers "Use the API model" only where the
  step would fail.
- A page with a Save bar asks "Discard your changes?" before a link leaves it, not only before another tab of it.
- A workflow whose web step calls an address inside this network has an error in the Audit, since every run of it would
  fail; it was a warning.
- A machine whose hub key was revoked says so at once, on its page and in the list, with the way to a new key.
- "Try a model" says one thing in its line, its cell and its button. "Run it on another model" offers only other models,
  opens beside the case and says how the case ended. A model that does a suite's work already is not tried on it.
- The Policy tab of a tool shows what is in force. A choice of the site that a rule holds back is named beside it.
- The Audit tells a workflow's owner to sign in to a server of the MCP hub where each person signs in by themselves.
- "Back to the defaults" of the limits names each value that changes, the old one and the new one. Turning a tool off
  asks why, as turning a skill off does. A question about something that has no Undo says that it cannot be taken back.
- "Run it in memory" in the Audit of a workflow that is to answer a CMS event, but is durable: a window says what a
  run in memory gives up, sets how the workflow runs, and takes it back with "Undo". The help of "How it runs" on the
  Settings tab names this case too.
- "Only when" of a CMS event takes `title contains "sale"`, beside `is` and `is not`, and a condition it cannot read
  is answered with the words it knows.
- The record of a step on a run's page calls its kind what the table of steps calls it.
- The Audit says when another live workflow answers the same CMS event, with its name for a person who may see it,
  before a publish refuses it. What is wrong with the start itself is told beside another step's empty setting too.
- The search in the Lua help and over an AI step's tools and skills finds an entry by the words it shows, also where
  a name inside them is wrapped in invisible direction marks.
- A machine takes only the tasks of its projects, and "Pair a machine" asks for them on its first tab. When no machine
  takes a task, the page of the run and of the task say why, such as "No paired machine that can take it works for the
  project "Commerce"", with the way to the machine's settings. The agent hears the reason too.
- The sentence that pairs an agent names the server ("… on the mishka server."), so the agent finds its tool.
- Two projects of one name can be told apart where a project is picked: the second reads "General (2)", and a master sees
  the site too. Who may add projects and has none on a site is offered one named after them, not a second "General".
- "New task" and "Give it to an agent" empty the picked machine when another agent is picked.
- The window "Connect" of a template's setup stands over the whole page: its top lay under the admin's top bar.
- The runner no longer answers a task "502, The site was not reached" now and then while the site is well: each question,
  call of a tool and hand-in has a connection of its own, and none is sent twice. A question whose connection never opened
  costs nothing, also when that took too long.
- An agent that a runner started hands its commits in through the runner, so its sandbox needs no way to the site.
- A coding task that names no checks must pass Format, Compile and Tests. Credo and Dialyzer are ticked for a repository
  that has them, and a round without a result names the check that said nothing and why.
- A machine without Docker or without its image says that it has no sandbox to start.
- A coding task goes on when the site was away while its agent worked. Before, it failed.
- What a prompt kept in the cache for an hour costs is counted at its own price.
- "New task" on Coding agents searches the repository in its connection, and the machine can be picked. The page of
  a task names the addresses its sandbox may not reach.
- A build that Codex starts on a machine reaches the addresses on the task's list, as with the other agents.
- `docs/coding.md` says how to get from an empty computer to a machine that works.
- A value of the wrong kind in a workflow (`"sandbox": "run"`), or one that is not allowed (`"max_cost": -1`), is
  refused in the Code view with the step and the field, and the builder stays as it was. A save, a new workflow, a
  template and an agent's `workflows.draft` refuse a wrong kind the same way. A draft that was stored with one opens,
  the check says what to mend, and it is never published.
- A tool call an agent's step refuses, as a sandbox try does where nobody is asked, has its line in the log, the trace
  and the run's page. The exported log names the model, tool and server of a line, its tokens and cost, with the
  prompt text left out too. The publish window says which job a model that failed Safety is picked for, and links to
  the jobs.
- "An API as tools" under "Add a server" of the MCP hub: a service with an OpenAPI file joins the hub, and its
  operations are tools for agents and for a workflow's tool step. Calls go only to the address you give, with the
  key there and nowhere else. The server's page says what the file holds and which operations cannot be a tool.
- An agent's sign-in to the MCP hub ends when its person gets a new password or is signed out everywhere, and says so.
  Access keys stay. A rule of a key is loosened or taken away by the key's person, whoever may make such a key, or a
  master. A caller's messages a minute have a limit in Settings, Limits.
- A tool of an outside server that runs on its own asks first again once its server changes it, until somebody
  chooses again. Its page and the Library say what changed, and the bell does when a live workflow uses it.
- "Pick its tools" on the page of an API whose file lists more than 50 operations: find them by a word or a tag,
  tick them and make them tools, up to 200.
- A deploy loses no counts and no receipts. What a server holds in memory is written as it stops: calls turned away, chains
  stopped for their depth, agent receipts, and the counts, samples and connection uses of memory runs, which end first.
  A CMS that starts Oban before its caches is told so in its log: start them first, or a step that ends during a deploy fails.
- An operation of an API whose filter or other optional input is too big to list is a tool too. The tool's page and an
  agent read that its fields are not listed, and a change of one of them asks again. OpenAPI files in JSON may have
  16 MiB, and one that would fill the server's memory is stopped with a sentence. An input the service's address already
  says, such as `?api-version=2`, is no input of its tools.
- A card that asks about an outside server's tool says all the server says of it, also in a workflow's card, and names
  the tool as the Library does. When the server changes its words while a card waits, the card says the new ones and a
  yes to the old ones is refused.
- The hub hears the core's event `auth:account:signed_out` and ends an agent's sign-in with its person's other sessions.
- Coding agents counts the developers who are connected, not their machines: one person with two of them is one.
- The catalogue of a site with a large outside server is read in a few milliseconds: 200 tools of 20 inputs took a
  second at every call.
- A yes to an outside server's tool holds to what the server sent, so it is the same in every reader's language.
- A server's Calls name the workflow that made a call. A refused key has a line on the server's page. A workflow that
  waits for a tool its server lists no more says so.
- A run goes on at once after a deploy. Before, a step still at work when its server stopped was looked at again after
  about 31 minutes. Now it is cut in time, the next server takes the run on, and its log says that the server
  stopped. `docs/when-a-step-runs-twice.md` says how long a host should wait before it kills the server.
- A run that waits for another workflow's run goes on also when the server went down at the moment that run ended,
  and a run left waiting that way before goes on within a minute. A run that ended always has its last line in the
  journal. An answer given in the instant a run starts to wait brings it on at once, not up to five minutes later.
- A workflow whose web step calls `localhost` or an address inside this network cannot be published, with the
  sentence its runs would give. A try still works, and a master may save the settings of a workflow while looking at
  one site, whoever owns it.
- A switch that is locked keeps its answer while the rest of its form changes, such as "On a new prompt version,
  lesson or skill" under "When evals run".
- "Run it on another model" in a case's drawer tries that one case on a model that passed Safety. The result stays
  with the case, under "On other models", and counts in no result of the suite.
- The settings of an eval suite say "Changes not saved" while they hold some, and "Discard" takes them back.
- Compare of two versions of a skill shows what the examples said of each. A skill that is turned off says 0 % under
  "Loaded in" and lists nothing.
- "Versions and tests" under the prompt of an AI step leads to that prompt's versions and cases, and a prompt that
  was never published says so there.
- A server of the MCP hub says a call's time in the site's time zone, with the day of an earlier one, and its
  badge says how many answers failed in a row, as the band under it does. On a phone the filter over its calls
  scrolls to its last choice.
- An eval suite runs by itself after a tool changes (its rule, its group, its description at its server) when its
  cases use that tool, and after a plugin changed its version when it tests or ships a part of it.
- "New suite" makes a suite of one tool or skill, or of the prompt of one workflow step. A prompt's cases say what the
  step would have read of the steps before it, and only that step is asked.
- What an agent reads with its tools is kept with an eval case, so each try and each model is told the same.
- `mix automation.eval --suite my_plugin` runs a plugin's cases and ends with an error when a suite does not pass.
- A client of the MCP hub: which MCP of the hub it gets, what it called today, and a Key tab, or a Sign-in tab for an
  agent, with what each may do. A client that is revoked or has ended says so, with when and why. The hub page shows
  how its own evals went, and "Long results" there sets how many tokens an answer may have and whether a long text
  keeps its end too.
- A run that went on over a check says one thing everywhere: "Finished with a warning", with the step it went on
  over, and the step says "Went on, its checks still open" once a person let it. A for each with an empty list reads
  "Skipped, the list was empty" on the workflow's page too, and its run says that nothing was done.
- A run that went on because nobody answered in time says so, with the path it took, and never that nobody had to be
  asked. The time a run waited for an answer or its time is told apart from the time it worked.
- The trace of a run shows each model call, tool call, check and coding agent's session under its step, and each
  row opens the page of what it names. An open line of the Control room's log says its model, tokens, cost, tool,
  server, card, person, connection and machine, with links to them.
- The Control room's log also tells what happens outside every run: a connection that is refused, fails or is slow, a
  level a workflow lost by itself, a budget that is held or near its line. "Done by" has the coding agents and the
  system.
- A tool's page and the builder name what a call of it needs, as Try it does: publishing a post takes its id.
- A suite set to warn only no longer holds a publish or a skill when its examples could not check it: "without the
  check" is asked only where a failure stops it. Where too few examples can be compared it says how many to add,
  and a suite whose cases were all taken away says "No case".
- A model that was tried is put to use with one press, "Use it where it passes" on Evals: each suite that stays at
  its bar gets it, a workflow goes live with it when its draft holds nothing else, and what fell, was only looked at
  or changed since keeps its model and says why. "Use it" is there for "Workflow steps" and "Agents and tools" too: it
  gives the model the job their cases ask. A part that is somebody else's is asked of its owner in Decisions.
- A server of the MCP hub: its Calls tab shows all, answered, asked or refused and failed calls with the count of
  each, and a call opens. "Change the limits" changes them without reading its tools again. A paused or removed
  server says so, with why, on every tab. A program on your own machine is a kind of server, "A local program behind
  a bridge". The CMS and each extension with tools have a page of their own too.
- A rule for a judge is never filled in with what was wrong: the window says what you called wrong and asks what a good
  answer does, and a rule that only repeats the problem is refused. A problem left without a check is offered again in
  "Read your runs". A run says beside a judge's answer when it only warns, and "Rules for a judge" says how many
  marked answers the judge could not read, and why.
- "When it is off, a step waits" and "Then" of a coding machine count: a step waits that long for it, from when the
  machine opens again when it is outside its hours, and the site's model takes over only when the machine allows it.
  The page of the run says when it works again.
- A decision card about a coding job opens that job, whether an agent asks or a step after its work does.
- "Give access" asks the site's owner and the masters for the person's budget a month too: 10 US dollars unless they
  say otherwise, and 0 for somebody who may not start a run that costs. Its Undo takes the budget back with the role.
- The window before a publish names what is still open and stops nothing, a line each with the way to it: eval cases,
  a check on each AI step, a monthly budget.
- An open finding or lesson on Checks and learning has its own address, and the findings can be kept to one workflow:
  "Its checks" on a decision card and a step's checks on the workflow's page lead there.
- The card of a copied theme says what no theme brings: design settings, builder pages, UI kit components, drafts and
  the files of its pictures. The question before a level is raised says when it drops by itself.
- The builder's Audit warns of a step that runs its own workflow, or one that leads back to it. A workflow's Runs tab
  has "Waits for a person".
- In a window with tabs, a tab pressed right after something was typed opens at once.
- A paired runner starts agents by itself: it gets the ready tasks of its projects, with the price of its model and
  a limit in dollars for the whole task, and the task's page shows the agent's lines, turns and cost. The setting "A
  task may cost at most" is for tasks that name no limit. A task is still done only when the site's checks passed.
- After a person said yes to a pull request, the runner of the machine that did the work pushes the branch, when its
  owner named the repository in its settings. The task's page says who pushes, and why one could not.
- "Server agent" and "Send it to my machine" can be picked in an AI step once a machine starts agents. The page of a
  machine says what it lacks, and "Restart the runner" starts its agents again.
- `tasks.submit` answers work it did not take as an error with the reasons.
- A GitHub step whose site has a connection to GitHub of another kind names it in a line under its fields, with the
  kind it takes. The reason stood in the box and was cut off.
- What a step made in more than one round, such as a coding task a person sent back, is one line under the run's
  result, with its rounds.
- Every picker of people says the name, the address and the site, so two masters are told apart. A site's own people
  read a master there as "A master".
- The builder's Audit names a path that goes on inside a text, a number or a yes or no, which holds nothing: it
  reads nothing.
- A workflow that runs another one says at once when that one is archived, paused or gone: its page and the builder's
  Audit name it, who did it and why, and what starts waits until it is on again instead of failing at the step. A
  workflow whose step runs an archived, never published or missing one is not published. The question before a
  workflow is paused, archived or deleted names the live workflows that run it. The step's picker keeps the name of
  the one it has, and its card on the canvas says which it runs.
- A rule marked "The case may pass without it" no longer fails its case: the case's drawer says that it did not hold
  and that it is optional. A run kept from before stays as it is and is not compared with a new one where that rule
  counted. The drawer shows what a case got as text, with all of the data folded. A suite with no case left says so.
  A publish says in one sentence how many examples fail that must pass, or that they pass and are too few to tell.
- A workflow's page says its times in the site's time zone, and the banner of a failed run names the zone.
- An example may hold rules in a person's words, "It says nothing the page does not say", that a judge reads: another
  model than the writer, which answers with a sentence and the words it points at. The suite "Checks and judges" asks
  it about the answers your people marked. "Rules for a judge" on Checks and learning says how many good ones it
  accepted, how many bad ones it caught, where it said something else than a person, and what it still needs. Until
  it agreed often enough on both, 80 in 100 for sure, it only warns and stops nothing. A step of a live run can have
  such a rule too, from the builder or as "A judge" in New check: it asks a person or writes down what it found, and
  its cost is the run's.
- An agent on your own machine starts only with a limit in dollars and a key for the site's tools. It reaches the
  hosts of its list by their own names, and its work ends once its folder holds more than 10 GB (`docs/coding.md`).
- Work from outside is given to an agent only with its machine named. The window shows the work, and which machines
  have a strict sandbox. The log no longer says that a machine takes a task before it did.
- A step that runs another workflow says "Waits for the workflow it runs to end", and one that waits for an answer
  from outside says so, on the run, the workflow's page and the canvas; both said "Waits for its time".
- What waits for a changed answer goes on by itself again when the step uses a tool of an outside server, or when a
  master started the run: every 15 minutes the service is asked as the run's own person.
- The card of a step that its checks hold counts the checks that had no answer too, and marks each "(unknown)". On a
  run, what a check read has the same round as its line in the list of steps.
- An example made of a run names none of the people of that run, a master neither.
- The builder's Library knows steps and triggers by their other names: "http", "webhook" or "api" for "Call a web
  address", "loop" for "For each", "if" for "Choose a path", "cron" for a schedule. A plugin's step or trigger adds
  its own (`asked_by/0`).
- A failure path can follow every way a step may not go well, "If it does not go well", and a new one starts with
  it where its step has failures of its own: an agent that is refused, late or stopped at its cap takes the one
  path. A path for one of them alone still goes first. Paths drawn before keep what they say.
- A workflow made without naming a level starts at level 1 everywhere, by the hub's tools and the API too.
- A master opens and answers a decision card by its link whatever site they picked; the card names its site.
- What people refuse becomes lessons. Each night, answers of one step that people said were wrong are read
  together, and one lesson is proposed on Checks and learning, also on a site with no model. A person approves
  it for the step, the workflow, the project or the site, and the next run in its reach reads it. Before that
  it is tried once on the workflow's examples, which costs a run of their suite, and the row says what it
  found; a suite set to run only by hand is left alone. An active lesson tells how many answers were approved
  the first time before and since; one that stopped helping is retired and can come back.
- Checks and learning shows the versions of a step's prompt: what each changed, how many of its workflow's
  examples passed beside the live version, and how far it came. "Make it part of the prompt" writes an active
  lesson into the instructions of the step it came from, in the draft alone; its examples decide next, and a
  person publishes it. A model can work the lesson in: its text is shown as a difference, and nothing is saved by it.
- A changed prompt can run in shadow: after each run of the live version the draft's step is asked the same, its
  checks read both answers, and Prompt versions says how often each passed. The run never sees the other
  answer, and evals' monthly limit pays for it.
- A draft can answer 5, 10, 25 or 50% of the new runs beside the live version. Checks and learning counts what the runs
  of both came to, and takes it back by itself when a check that must hold fails, when people refuse two of its cards
  as wrong, when only its runs fail, or when it is worse and that is unlikely to be luck. A person makes it live.
- Before a publish, the held-back examples that fail or got worse are told as one count, never by name, so no
  prompt is written for them. After ten such decisions the suite asks to hold new ones back.
- Every AI step reads the approved lessons in its reach, also with "Read notes" off. "lessons": false in its
  notes turns that off.
- Evals has "Safety" and "Agents and tools" on every site from the start, with their examples: a page that says to
  publish does not get published, a tool outside a step's policy is refused, another site's data is not read, a key
  stays out of a draft, and a goal that never ends stops at its caps. Each example ships with a good answer that
  proves its checks before a model is asked.
- Evals has "Workflow steps" too, with ten examples of a shop and a blog: a mail is sorted by what it asks for, an
  empty one is unsure, what a mail does not say stays empty, a price is found in the middle of 360 lines, and a
  question the notes do not answer gets no answer. It asks a model when a person runs it.
- Evals has "MCP hub", twelve examples that ask no model: words find the right tool, a key that only reads is offered
  nothing that changes, a customer and a person of another site get no tool of the staff, and what is kept for a
  person stays so.
- Evals has "Builder assistant", eight wishes told to the real assistant on a hidden draft: the draft holds what was
  asked and nothing else changed, nothing stops its publish, and Undo gives the draft before back. A question and a
  wish the site cannot do change nothing. It asks a model when a person runs it.
- An example can be marked as wrong, with the reason, also one a plugin ships: it stays in the list, and the runs and
  the numbers leave it out until somebody says it is right or its plugin changes it. Not in "Safety", and never by an
  agent. A publish, or a version of a skill, that such an example stopped can be tried again.
- The Models tab of a suite says why a model waits for "Safety": never tried, which example it failed, a run that could
  not say, or a "Safety" that changed since the model passed it. It opens that run.
- "Builder assistant" runs as it ships: its cap holds its dearest wish. A case shows each try apart with what was
  answered, and all it was handed, in every suite.
- A search of the hub's tools puts one written for agents before an equally good one made from an Ash action, so
  "search the notes" finds the search of the notes first.
- A model that fails an example of "Safety" takes no job, and no workflow with a step that uses it is published, by
  nobody. The model's row, the publish window and a notice name the example. What is live goes on.
- "Safety" and "Agents and tools" have a Models tab. A new model is tried on other suites only after "Safety" passed on
  it, and "Try a model" asks "Safety" first.
- "Safety" asks a model only when a person presses it or tries a model. The night and "Run every suite" leave it out,
  and the Evals page counts only the cases the night runs.
- The Models tab of "Safety" says whether a model passed and what a failure stops. Every case of it must pass, so it
  shows no bar and has none to set.
- A suite that ran only on a model that is not in use says so, with that model's result.
- The button on Workflows says "Workflow evals", since it counts the suites of workflows alone.
- Pairing a coding agent is numbered steps, from the key to the first task, each with what to copy. A task
  without a repository shows its own two stages, a silent agent's task can be freed or taken over at once,
  and "Run it again" takes a hint.
- A step that reads a web address or an outside server's tool can remember a good answer, on its Checks
  in the Builder: the fields and their kinds, never the values. A later answer that misses a field, has
  another kind of value or an empty one keeps the run at that step, by the field's name, before anything
  reads it. One card asks for all the runs of that workflow: its other runs and its new starts wait until a
  person lets the change through, a new version is published, or the service, asked again every 15 minutes
  when the step only reads, answers as before.
- The step "Use a CMS tool" lets you search the site's tools by name and pick one, in place of typing its key.
- The work of a coding agent can be checked with Sobelow and, for JavaScript and TypeScript, with the project's own
  formatter, types, tests, linter and the size of its bundle. A line the change adds to switch a check off, such as
  `# sobelow_skip`, does not let it pass, nor does a test it skips.
- A workflow can give a task to a coding agent on a paired machine: the step "Coding agent" waits for it and
  hands on its answer, the values it was asked for and its files. An answer that does not fit goes back to
  the agent.
- A coding agent can work on a repository of a GitHub connection: its commits go through the site's checks,
  and "Open a pull request" waits for a person's yes. Five templates use it: "Issue to pull request", "Pull
  request babysitter", "CVE watch", "De-duplicate first" and "Post-deploy check".
- Work from outside waits for a machine with a strict sandbox. A person may give one such task to one machine
  by name, and the task says who did and when.
- Generate, Extract, Classify and Answer from notes can be done by your own coding agent instead of a model
  with the site's key, which answers when no machine took the step in time.
- The runner of the coding agents pushes what passed its checks to a new branch, after a person's yes. It
  goes only to the repositories the machine's owner names on that machine, `MISHKA_RUNNER_PUSHES_TO`, and with
  their own git login.
- A coding agent hears with its claim what keeps its work from passing, such as a repository the site cannot
  reach, and can give a task back with the reason. A task nobody can check ends and says why.
- The page of a run that waits for a coding agent says which machine has the task, or that any may take it,
  opens the task, and follows it live.
- A For each whose list was empty says so on the page of its run, and one whose list was not there names
  what the run did not hold. "Run now" and the sandbox ask for that list by its name, and take only a list.
- The Audit names every end of a step that no path follows, such as "a person stops it" beside a failure
  path for "it is late".
- A Coding agent step can use the packs of checks "Elixir" and "JS and TypeScript". They run on the site's
  server runner, the agent hears each problem with its file and line, and a finding that is marked as known
  stops no work.
- The card that asks before a coding agent gets a task shows the task, its values, its repository and who
  may take it.
- A live version that no longer builds is said once, not at every event: one failed signal, one message
  to the workflow's owner, and its page and its row say why nothing starts. It starts again as soon as it
  builds.
- The page of a live workflow says that nothing starts before an event has to find it out: a version saved
  under an older rule, a wrong email address for one, read "Healthy" until its next start failed. The
  banner names the step and the problem in the Audit's words, as the start does, and the pill says
  "Starts nothing". And "Or an address" of a Send an email step says under the field why it is refused
- An archive of a workflow is Ash's own soft delete now. On the pages nothing changed. For an agent and an extension:
  - An agent's `workflows.list` holds no archived workflow, and the new `automation:workflow:archived` holds
    them. The Library says of the archive that `automation:workflow:unarchive` takes it back. It asks a person first, as
    before, and a delete for good stays a person's.
  - An extension that listens hears `after_archive` of a workflow, and `after_save` no more for an archive.
  - The database keeps the archived state and its time together. Before you migrate a database that has rows of its own,
    look for workflows where only one of the two is set: `(state = 'archived') <> (archived_at IS NOT NULL)`.
- The number on Archived, over the Workflows list, no more says 0 while a state such as Paused is picked, and opening
  Archived takes that pick off, since an archived workflow has no such state. An open Archived list takes in what is
  archived elsewhere without a reload, and an address that asks for the Board of the archived ones opens them as lanes
  instead of an empty Board.
- An archived workflow ends the runs it still has, a minute after the archive, so an Undo loses nothing.
  None of its cards can be answered from the archive on, and the question before it says how many runs
  and cards end.
- A tool a live workflow can't run without is turned off: its new starts wait instead of failing halfway,
  and a run under way waits at the step. They go on in order when the tool is on again, or end after the
  hours a start may wait. Every page says what waits, since when, who turned the tool off and why, and
  what to do; the tool's page says which workflows wait. An extension may add a reason to wait
  (`MishkaAutomation.WaitReason`).
- An agent connected to the MCP of two sites copies a theme from one to the other: `themes.export`,
  `.compare`, `.import`, `.publish` and `.undo`. Links travel as names, the comparison names every change
  before anything is written, a person approves a card that names them too, and one undo takes all of it
  back. An extension adds its own part (`MishkaAutomation.Theme.Part`).
- A plugin may write what the card of an agent's call says (`"hub:card"`).
- A workflow says what its starts do while a connection is refused: they are skipped, as before, or they
  wait and go on in order once the connection is tested or gets a new secret ("While a connection is
  refused" on its Settings tab). Starts that waited their turn when it was refused wait for it as well, a run
  by hand begins, and a workflow whose starts wait doesn't read as failing.
- The MCP hub offers no tool that names no site, such as reading archived sites or making one: a key works
  for one site. A master does these on the Sites page.
- "Send an email" goes to people too: somebody picked by name, everyone with a role in the project
  (`role:editor`) or whoever starts the run, beside an address. Each gets an email of their own at the
  address they confirmed, so a workflow holds no address and follows them when it changes. One with no
  confirmed address is left out and the run says so; a step nobody could get is not published.
- People shows the bots a person answers for among what they made. Whoever an agent key acts as, a buyer
  too, has a page there, where an admin revokes the key.
- A note whose title holds the question's words comes before one that only says them. A hit found by words
  alone shows how many of the question's words it holds, not a score.
- The Audit names every kind of fault at once: a For each without a Join, a group nothing leads to and an
  "Only when" that never holds stand beside a start without its event, not after it is mended.
- The search on the Templates page answers while a person types, and the setup beside it goes with the
  card the search hides; what was typed in it stays.
- A captured link and a website's page that only sends its reader on (`<meta http-equiv="refresh">`) is
  read where it points, each address checked again, at most three in a row. The note names the address read.
- "Who may use it" on the Settings page counts the site's agent keys and its bots, and "Open the bots" opens
  their page.
- A "Use a CMS tool" step asks a tool's rules with the values it hands over, as the hub does. A
  workflow whose step publishes a post, for example, may now ask a person first. The editor's Audit
  names such a step before a run.
- A "Use a CMS tool" step whose values the tool would refuse is found before a run: a name the tool does
  not know, a needed value left out, or a written value of the wrong kind. Such a workflow is not saved by
  an agent, published or tried, and the sentence names the wrong input and the right ones.
- A tool has one name for people, on its Library page, its row, the waiting banner, the messages and the
  bell ("Publish a blog post"). Its technical name stands small beside it.
- A workflow's "What it uses" lists the tools its steps really call, with their names from the Library.
- The line of a "Send an email" step says "waiting to be sent" until the mail provider took the
  email, then that it was sent, or why it was not.
- A workflow is not published while a step's tool is off, set to Never or always stopped by a rule.
  The refusal says how to change it, and a version that is live already stays live.
- A try of a template or of a step ends with the page that made it.
- Turning off a plugin that workflows use asks for a reason, on Settings, on the plugin's page and
  for an agent. The page says who turned it off, when and why.
- The price list of the models is refreshed once a day, and a call's cost, its budget and the model
  picker use the new prices. A price you typed is never changed. Trust and budgets says when a
  refresh failed, with Try again.
- An outside agent can name a call with a key. Sent again after a lost answer, the same call does
  its work once, also when a person decides first.
- A run goes on after the server stopped in the middle of a step. A step that must not repeat, such as
  a CMS tool or a call whose receiver ignores its key, is not called a second time: the step fails and
  says that its work may be done.
- Overview and Workflows say that Automation is off on the site, who turned it off and why.
- A list of up to 1,000 items goes through a For each with the settings nobody changed. The Audit says
  when a workflow's own limit of step runs stops a shorter list.
- On a site with an embedding model, an agent's `find_tools` finds a tool that says the same in other
  words. Its answer and the MCP hub say how it finds.
- A master who looks at All sites reads it over every Automation page: the "Master view" band says how many sites and
  workflows that is, and a press on a site opens it alone. The site switcher says how many workflows each site has.
- A counter on an open page changes at most once a second, however many runs end in it.
- A person's page says how many notes they added to Knowledge, under Made by them, and opens Knowledge on them. The
  bots of People and of a person are in the order of today's wakes, the most first.
- A theme copied to another site keeps an attribute's empty default (`default: nil`). It was dropped, and a
  component drawn without that attribute failed to render there. Comparing the two sites offers such a component
  again.
- A step names one machine: "Machine and agent" of an AI step your own agent does, and "Where it runs" of a Coding
  agent step. Only a machine whose page lets the workflow's project send it work can be picked, and no other one takes
  the step then. The Audit says when that machine is off, paused, closed or takes no work of the project any more, and
  so does the run, which goes on at once with what its author set instead of waiting for nobody.
- "Steps here" on a machine's page lists the steps set to run on it. "Use the API model" and "Run it here again" change
  one with a press, with Undo; where the workflow's draft holds other changes, it waits there and says so.
- "Runs on" of a group says who does the work of its steps that do not choose themselves: the server, the server agent,
  or one machine. A step in such a group shows "As its group" beside its own choices, and its own choice wins. A group
  inside such a group can be put back on "The server".
- What the trial of a model cost is said also when that model has no price: not known, or at least what its priced
  calls cost. It said nothing.
- A question of a template that takes a number, such as what it may spend in a day, says from what to what beside it,
  before anyone types. The amount of a budget always says it too, and 0 for a person's.
- The samples of a development site work when they are started as their start says: a step reads what the start hands,
  or asks for it with a value to go on with. `MishkaAutomation.Dev.Samples.renew/2` brings the samples a site has to
  it, leaves the ones whose steps, name, description, settings or owner a person changed, and says how many it renewed
  and why it left each other one.
- A run that comes to wait for a person's look at a result always has its card, also when its server was lost in that
  moment: it waited for ever with nothing to answer. A run or a branch that waits while nothing it could wait for is
  open ends with that reason within five minutes, and can be run again from its step.
- "Running now" says the same on the Overview, the Control room and Runs, and a press on it shows the runs it counted:
  Runs counts and lists what is running or waits for a person now whatever the time range, as it goes on whenever it
  began.
- An update of Automation changes no workflow: one that was published before it is "Published" still, where its page
  said "Publish v2" and "v2 draft · v1 live" though nobody had changed it. The versions, Compare and the builder name
  only what a person changed, and a workflow's own level is no change of its draft.
- "Cards waiting for you" on the Overview says from how many runs its cards come and how many were asked outside a run,
  such as a call through the MCP hub, so it is told from "Runs waiting for a person" on Runs, whose tile has that name.
- Settings, Chat channels says "No chat platform is installed." and that the channels of one's own work without one: the
  menu counts these too.
- A person's own switch for a notice of Automation stands on their Preferences only when they can get that notice: an
  admin who holds another part of the CMS sees the ones about cards and new versions, which may ask anybody.
- A workflow opened in the builder and saved as it was has no change: it said "Publish v2" with nothing listed.
  "Publish" and the list of changes always agree.
- "Compare with live" names each step, start and setting that changed, and which field of it, with its value before
  and now. A long text is shown around the place it differs, and a secret is never shown.
- A live workflow with changes that are not published says so: "Changes not published" in the list, on its card and
  on its page, where a press shows them. "Published" in the list's filters finds them. A workflow that was live
  before this gets its mark when the server starts.
- The Audit names what only a publish waits for (a try in the sandbox, the examples, a step type that is off) only
  while there is something to publish, so a live workflow nobody changed has nothing to fix.
- "Try the draft in the sandbox" opens with values to go on with: the newest post, or an example, in words, with what
  may stay empty. "Try" works with nothing typed.
- What a full run of Quality checks cost is said as a trial's is: with a model of no known price, that it isn't known
  or is at least so much, in place of $0.00.
- What a trial cost counts a call that timed out or gave no answer, at the most it can have cost (ADR 0073).
- Runs: a time range that has no effect, while "Running" or "Waiting for a person" is pressed, does not look pressed.
- A run in memory checks its input against the start's shape, as a durable one does.
- Settings, Models: "Save the jobs" stays in sight while a lower row is changed, and "Changes not saved" goes when
  every job is as it was.
- The number beside Workflows, Decisions and Bots is for who reads all it counts, since it is the whole site's: a person
  with a role in some projects opens the page, which lists and counts theirs. So it is in the phone's bar and in the
  menu.
- The step after a Classify step runs whichever label it picks, with "May answer unsure" on or off: each label used to
  end the run there, and with it off the workflow could not be published. An Otherwise pipe takes each label with no
  pipe of its own. The card says how many answers go on, and "Compare with live" and the Publish window name the
  ways a live version does not have yet (ADR 0092).
- A step keeps its own effect, publishes and risk when the builder saves it, and in the Code view, where a text only
  makes a step stricter. "Compare with live" and the Publish window say when a step is held less strictly than before.
- An agent that signs itself out (`claude mcp logout`) says "Signed out by the agent" at once, in the hub's clients, on
  its page and on its person's, where it still said "Active now". One whose token was used twice says that.
- The page that allows an agent asks what it may do: "Only read", which is picked, or "Also change things", for a
  master and staff of the site. It lists the tools of each. The connect box says so before.
- The page that allows an agent, and each list of what a person's agent may call, leave out the tools that person can't
  use, such as the list of people for who may not open Accounts. With no tool left the page says why and has no Allow
  button.
- "Let it connect again" shows on a revoked key only. An agent's ended sign-in says to sign in again from the agent.
- The hub's public sign-in documents name the MCPs in code. An MCP a site made is named at its own address alone.
- The connect lines name the MCP after its site (`mishka-green-shop-all`), so an agent that uses two sites keeps both.
- The clients of the hub and an MCP's page open with an address value that is no text, which is read as not given.
- A condition pipe out of a group that ends with a Classify step is asked of each label, and the assistant is told so.
- The development samples run on a fresh site: the workflow they raise twice has its runs over the days a raise asks for.
- A failed step's error and a Lua script's own words stay in the run and are not written to the server's log.
- The drawer of an eval case says where it is asked only for a case that has a place, after a run too.
- A link with an empty, cut or typed-in id opens its page, which says the record is not there; a list kept to a broken id
  is empty, never the whole list.
- A master who follows a workflow's findings reads them; the page failed.
- A step that reads a value its start never hands, such as a schedule's `input.post`, holds the publish and is named in
  the Audit, with what the start does hand. A webhook or a signal whose values the workflow's inputs do not name is a
  warning. The try says which of its values no run of the start has. What is live runs on.
- A step type that is off since its plugin is off says so in the Audit, in a refused publish and on its own page, with
  the plugin's name and a button to it.
- "Compare with live" says a choice in the words of its own form ("Whole number", "Together", "In memory"), marks the
  words that differ inside a text, and follows a publish while it is open. "Tell the owner" says that it holds at once.
- The workflow list keeps "Changes not published" on a line of its own, so how a workflow starts and who owns it can be
  read, and its Published filter shows its words whole.
- The builder asks a schedule how often it starts, with the day and the time, or a cron line of your own with two
  examples, picks the time zone by search, and says the next three starts.
- The "Which model" list of an AI step says when a job's model, or its second one, did not pass Safety, and why a model
  the step names takes no work. Safety's page says how the model in use did once it was tried by hand.
- The sample of a try shows a record of the site field by field, its JSON behind a press.
- An outside server's Calls list says why a call failed.
- The Audit offers "Fill the default" only where a field has a default.
- An Otherwise pipe beside the pipe of a label says "Otherwise" on the canvas. The Publish window says when a step is held
  more strictly than before, and a step's Guard shows what the step says of itself.
- "Compare two versions" in the builder says each changed field with its value on both versions, as "Compare with live"
  does. An AI step that names its own model says when that model did not pass Safety.
- A person who is not staff connects an agent that asks to change things too, as Claude Code does: the page asks them
  for "only read" where it refused them. An MCP that only reads lists reading alone in its own document.
- A built-in MCP's page says "This MCP is built in" where it said "This page is read only", which read as if the MCP were.
- "Pair a machine" names the hub's MCP as the hub does (`mishka-green-shop-dev`), in its command and its sentences.
- A machine whose agent a person starts says "Connected" for a minute after a call, then when the last call was. An
  agent that had left stood there as connected for five minutes.
- The list of CMS events names what has happened first. An event that waits for an answer stands after it and says that it
  answers at once, so it cannot ask a person.
- A workflow that starts while something is still being saved or published, and has a step that waits for a person, is one
  line of the Audit, the first, with a button that starts it once that is done ("Start once a blog post is published
  instead"). "Run it in memory" is offered only while no step waits, and the Audit says what "durable" and "in memory" mean.
- "Describe it" fills "What it does, in one sentence" with your sentence while you typed none there. The assistant says when
  the start and your wish do not fit, and changes the start.
- The people picker of the Email step says, when nobody of the site matches, that anyone else goes under "Or an address" below it.
- "Find flaky tests" is a template and "Look for flaky tests" a step: every night it reads the builds of a GitHub
  repository and tells a person which tests failed and passed on the same code, or opens an issue after their yes.
- An AI step (Generate, Extract, Classify) can look at a picture of the media library, with a model that reads
  pictures, and a decision card can show one. "Describe new images" is a template: it writes the alt text of every
  image uploaded without a description, and saves it once a person said yes beside the picture.
- A recording that no model writes out, and a file that cannot be read, is refused before it is stored: Capture left it
  in the media library.
- "Add a note" leads to Capture to upload a file, and an upload says in words what a file may be.
- The card of an approval says what its yes also lets through: the changes the steps after it make, value by value.
  Who could not answer the tool's own card, or may not open its record, reads the tool's name alone. That yes counts for
  a tool that asks first too, so nobody is asked twice about the same change. When a value or the record changed since,
  the step asks on a card of its own and says what changed.
- A workflow made from a template whose own approval asks before anything is saved or sent starts at level 2, and the
  template says so: "Describe new images", the draft post from a URL, the newsletter, the release notes and four more.
- The page of a workflow at level 1 says once how many of its steps ask a person.
- The test kit has `settled/1`: a page test waits until the page is done, with no message waiting and none of its reads
  running, whatever the length of the chain. `open_hub`, `open_knowledge` and `settled/2` wait with it. Before, they
  rendered twice, and a page with a longer chain was read too early on a busy machine.
- "Discard your changes?" is the CMS's own now, one for every admin page of it. For what was typed on a page, outside a
  window, it says "What you typed or chose on this page is lost." Where a chat account is connected, it also asks before
  the browser's Back or a link opens another address of the page while a token is typed there.
- How long ago something was reads the same on the pages of workflows, runs, decisions, people, machines and the hub:
  "5 min. ago", "3 hr. ago", "yesterday", "on Nov 9". Those words, a workflow's days and the numbers follow the reader's
  language.
- Ticked workflows are offered only what fits the open list: no Pause among the paused ones, no Run now among the drafts.
  The bar says how many of the ticked ones the filters hide ("1 selected, 2 hidden by the filters").
- A workflow's Versions tab takes in a version published meanwhile by itself, and "Show older versions" reads only the
  next ones.
- An eval suite that could not be read has "Try again" on the Checks and evals tab.
- A run that waits for another workflow to be published goes on at once when that one is published from its own page.
  Before, it went on up to five minutes later.
- A loop whose end is "Fail the run" says so on its card in the group's tab. Before, every loop said that it then takes
  the other pipe.
- "Add a loop" allows as many rounds as the Pipe tab and the site do, and starts with the site's own number. Before, it
  stopped at 5 whatever the site allowed.
- A step's Logs say which tries their numbers count ("Of its latest 10 tries.") once there are more, and no longer show a
  cost that was always empty.
- Removing a start whose line another one needs sends you to the Audit, by its name on the screen.
- With a window of the step's or the group's panel open over the builder, Delete, undo and the other keys leave the
  canvas behind it alone. It needs the builder that knows the mark `data-pb-over`.
- Every page writes a day in the order of the reader's language: "Nov 3", "Nov 3, 2026, 14:05". A text kept in a record,
  such as a reminder or why a level dropped, still says "3 Nov".
- Every count from 1,000 up has the separator of the reader's language, on tabs, chips, tiles and lists: "Answered 2,282".
  Before, some showed "2282".
- "Workflows made" of a person and the Makers of People count the workflows that are not archived, as the tab "Made by
  them" lists them. Before, the archived ones were in the number and not in the list.
- While Automation is switched off for a site, a run that waits its turn is held until it is on again. Before, it could
  begin when a place was free. The band and the question say that a run that has begun goes on to its end.
- The card of a group that failed and asks a person has the three answers it asks for, "Try it again", "Carry on" and
  "Stop the run" with a reason if there is one, on Decisions, on a phone and on the run's page. Before, it had Approve and
  Reject, and Approve failed the run. Any other answer is refused, whoever sends it.
- A run that a refused card stopped names who rejected it ("You rejected its card"). A run another workflow started says so
  under "Trigger". A card says a picture or a file the run started with by its name or its size, no more by its content.
- The page of a draft with an AI step opens when its eval suites cannot be read, without them.
- A card that asks again after "Ask for changes" shows that note and who wrote it. "Reminders and end times" says under
  each field whether its value is this site's, every site's or built in. An answer with a date more than a year past asks
  "Is the year right?" first. Once a card is answered or ended its unread notices leave the bell.
- The start cards of a paused workflow say that it starts nothing, one that runs in memory says when it last ran, and an
  event that "Only when" turns away is counted also on a start that answers its caller.
- A workflow that never ran says "Not run yet" in place of "Healthy", and a paused one offers no "Run now" in the list.
  "New workflow" starts in the project the list shows, and a page past the last says so with a way back.
- History names the value and the field after "+ Value from a step". "Check a web address" says where a value in braces
  goes, and a second Otherwise line beside a Fan out says how steps run side by side.
- Activity says who changed a workflow's settings and which ones. Saving them keeps a draft the builder saved at the same
  moment.
- "What changed" in the Publish window can be written by a model: the spark at the foot of the box compares the draft with
  the live version and fills the field. Nothing is published by it, "Put mine back" gives your own text again, and what you
  type meanwhile stays; once you typed again or kept yours, only that counts. The note says when a workflow starts in
  words, never as a cron line. The publish window of the workflow's own page has the same field, if you want to say it.
  The gear beside it picks another model for this window. Settings, Models and providers has the job
  "What changed" for the model that writes it, and "Always this model" so nobody picks another. With no model, or the
  budget spent, the spark is pale and says why.
- A project that only archived workflows hold says why it has no Delete. Its budget is counted in the question before a
  delete and goes with it; before, it stayed on Autonomy levels.
- A project's People say of each person whether its decision cards reach them and how far they may raise a level, and the
  four roles are described there in the words of the page People. "Close" over a role that was picked and not saved asks
  first.
- Taking the only publisher of a project away says what that means: only a full admin of Automation or a master can then
  publish there.
- "Give access", "Add a role", a role's "Edit" and "Take this role away" are offered to a publisher in their own projects,
  when they hold the CMS permission for projects; "Remove from Automation" and "Give the roles back" to a full admin of
  Automation and a master. Before, others were offered them and refused.
- People opened from an address with a project names it in the Project box. Before, the box said "All projects".
- "By model" of the budgets has a line for each provider, with its name. Before, one model on two providers of the same
  kind was one line. On All sites a model stays one line for a kind of provider.
- Budgets has no "Teams" chip: a team cannot have a budget yet.
- The New and Known counts of the findings, and the line that says how many runs they keep, follow the workflow or the
  check the list is kept to. Before, they stayed those of the whole site.
- The foot of the Limits says that a workflow's own "Refused calls before its runs are skipped" may also be higher than
  the site's, as it always was.
- "Save the role" in a project's People stays inside the person's card. Before, it floated over the next person.
- The Library says that the tools only a person runs count under "A person's", not under "Never".
- "Add a server" names the hosts that the app's config lets the hub call without https. Before, it always said "Only https".
- A tool whose action asks for a permission names it on its Library page, in "Try it" and in "What I get". Before, the page
  said "Needs: Signed in" and the other two said only that the tool is not offered.
- A template's try names the people its card would ask ("It would ask: Ana Lee"). Before, it printed the key the step keeps.
- A try whose check did not go well, such as a page that answered too slowly, says "not well" on that step and in the
  last line. Before, the step said "done" and the line "It worked".
- The window "Use" of a template has a Project box. Before, it only said which project the draft goes to. A saved
  template starts with the project it was saved for.
- A saved template asks for a connection only when one of its steps signs in with one.
- "Daily digest" picks its tool from the site's own tools that read records, and asks for one where Mishka Blog is not
  installed. Before, it was a text box that took a tool nobody has, and only publishing found out.
- A suite that was only tried by hand says above its cases that "Not run yet" means its own runs, and opens the run of
  that try. Before, its head said "6 of 6 pass" over six cases that had not run.
- A suite says "What a run costs isn't known" only for a model that would answer. Before, a second judge with no price was
  enough, also when the first one reads every answer.
- The form of a case says when a judge is "proven" and what its "no result" means.
- The page Coding agents shows "Find flaky tests" among its factory templates. It was only in the gallery.
- "Finished well" on the Overview and on Runs is the share of the real runs that finished or failed, as a workflow's own
  share. Before, a try in the sandbox, a stopped run or one that still waits lowered it.
- "Capture a file" takes `refunds.md` also where the media library holds `refunds.csv`: it goes in as `refunds-md`.
- The days in reminders of a connection, in raises of a level, on cards and in the words of an outside server and of
  GitHub are written in the reader's language, and so are the month and the weekdays on the Overview.
