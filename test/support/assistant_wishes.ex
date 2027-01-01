# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AssistantWishes do
  @moduledoc """
  What people ask the assistant of the workflow builder (#323), each wish with what a good draft of
  it holds, in words and as a check. They are the first examples of its suite (#329).

  Two sets, never counted together:

    * `:tuned`: the tools' words were made better until these came out right, so they say the
      assistant still does what it did, not how good it is.
    * `:unseen`: written before the model saw them, five at a time. Their first answer is the
      recorded one, also when it is wrong: `misses` names what it does not hold. The cause of a
      fault was mended for every wish and proved on five fresh ones, never on the same.
  """

  alias MishkaAutomation.{AssistantMessage, Run}

  @since %{"since" => "2020-01-01T00:00:00Z"}
  @form %{"form" => "contact", "page" => "contact", "values" => %{"message" => "Hello"}}
  @film %{"name" => "film.mov", "size" => 6_000_000}
  @done "is done, and nothing in it stops publishing"
  @runs "a run of it does what was asked"
  @mails_me "mails the person who wished it, by who they are and by no address"
  @two_lines [{:text, "Line 1"}, {:text, "Line 2"}]

  @typedoc """
  A run of the draft with real-looking data, or nil when no draft is asked for: what starts it, what its
  models answer, the address that is `down`, and how it must end: with a person's card (`:waits`), well
  (`:succeeded`), or having told somebody each of these words, in any order.
  """
  @type run :: %{
          optional(:input) => map(),
          optional(:turns) => [term()],
          optional(:down) => String.t(),
          ends: :waits | :succeeded | [String.t()]
        }

  @typedoc "One thing a good answer holds: its words, and whether the draft it left, or both, hold it."
  @type holds ::
          {String.t(), (map() -> boolean()) | (map(), AssistantMessage.t() -> boolean())}

  @type t :: %{
          key: String.t(),
          set: :tuned | :unseen,
          wish: String.t(),
          holds: [holds()],
          run: run() | nil,
          misses: [String.t()]
        }

  @doc "Every wish."
  @spec all() :: [t()]
  def all,
    do: tuned() ++ unseen() ++ unseen_again() ++ unseen_third() ++ unseen_last() ++ unseen_mail()

  @doc "What of `wish` the `answer` and the `draft` it left do not hold, in words."
  @spec missing(t(), AssistantMessage.t() | nil, map()) :: [String.t()]
  def missing(wish, answer, draft),
    do: for({words, holds?} <- wish.holds, not holds?(holds?, draft, answer), do: words)

  @doc "`wish` as its answer is judged: all it holds but what a run of the draft does."
  @spec of_answer(t()) :: t()
  def of_answer(wish), do: %{wish | misses: wish.misses -- [@runs]}

  @doc "`wish` as its draft alone is judged, and a run of it; no answer is asked for."
  @spec of_draft(t()) :: t()
  def of_draft(wish) do
    holds = for {_words, check} = hold <- wish.holds, is_function(check, 1), do: hold
    words = [@runs | Enum.map(holds, &elem(&1, 0))]
    %{wish | holds: holds, misses: Enum.filter(wish.misses, &(&1 in words))}
  end

  @doc "What of `wish` a run of its draft did not do, in words: `run` is nil when it did not publish."
  @spec undone(t(), Run.t() | nil) :: [String.t()]
  def undone(wish, run),
    do: if(ends?(wish.run.ends, run), do: [], else: [@runs])

  defp ends?(_ends, nil), do: false
  defp ends?(:waits, run), do: run.state == :waiting
  defp ends?(:succeeded, run), do: run.state == :succeeded

  defp ends?(words, run) do
    told =
      for {_id, %{"output" => %{"title" => title, "text" => text}}} <-
            run.data["steps"] || %{},
          do: "#{title} #{text}"

    told != [] and Enum.all?(words, &String.contains?(Enum.join(told, " "), &1))
  end

  defp holds?(check, draft, _answer) when is_function(check, 1), do: check.(draft)
  defp holds?(check, draft, answer), do: check.(draft, answer)

  defp tuned do
    [
      wish(
        :tuned,
        "weekly_posts",
        {:run, %{input: @since, turns: [{:text, "Line 1"}], ends: :waits}},
        "Every Monday collect the new blog posts and send me a summary to approve.",
        [
          ready(),
          {"starts every Monday", &starts_at?(&1, ~r/ \* \* (1|MON)$/i)},
          {"reads the posts of the blog since its last run", &reads_new_posts?(&1)},
          {"writes a summary, then asks", &in_order?(&1, ["ai.generate", "approval"])},
          {"asks the person who wished it", &person?(setting(&1, "approval", "answered_by"))}
        ]
      ),
      wish(
        :tuned,
        "contact_form",
        {:run, %{input: @form, turns: [label("complaint")], ends: [""]}},
        "When our contact form sends a message, sort it into question, order or complaint, and tell me at once when it is a complaint.",
        [
          ready(),
          {"starts when a form is sent", &(event(&1) == "page:form:submitted")},
          {"sorts what the form holds into three",
           &(match?([_, _, _], setting(&1, "ai.classify", "labels")) and
               to_string(setting(&1, "ai.classify", "prompt")) =~ "input.values")},
          {"tells the person who wished it, of a complaint only",
           &(person?(setting(&1, "cms.notify", "to")) and
               reached_by?(&1, "cms.notify", "complaint"))}
        ]
      ),
      wish(
        :tuned,
        "morning_check",
        {:run, %{down: "example.com", ends: [""]}},
        "Each morning at 8 check that https://example.com answers, and tell me when it does not.",
        [
          ready(),
          {"starts each day at 8", &starts_at?(&1, ~r/^0 8 \* \* \*$/)},
          {"asks the address",
           &(to_string(setting(&1, "health_check", "url")) =~ "https://example.com")},
          {"tells the person who wished it, when it does not answer only",
           &(person?(setting(&1, "cms.notify", "to")) and
               reached_by?(&1, "cms.notify", "unhealthy"))}
        ]
      ),
      wish(
        :tuned,
        "page_to_post",
        {:run, %{turns: [{:text, "Line 1"}], ends: :waits}},
        "When I give it a web address, read the page, write a blog post from it and ask me before the post is saved as a draft.",
        [
          ready(),
          {"asks for the address", &asks_for_a_value?/1},
          {"reads the page, writes, asks, then saves",
           &(in_order?(&1, ["http", "approval"]) and in_order?(&1, ["approval", "cms.tool_call"]))},
          {"saves a post of the blog, as a draft",
           &(setting(&1, "cms.tool_call", "tool") == "blog:blog_post:create" and
               (setting(&1, "cms.tool_call", "args") || %{})["status"] in [nil, "draft"])}
        ]
      ),
      wish(
        :tuned,
        "new_file",
        {:run, %{input: @film, ends: :waits}},
        "When a file is added to the media library, wait one hour and then tell me its name.",
        [
          ready(),
          {"starts when a file is added",
           &(to_string(event(&1)) =~ ~r/^cms_core:media:.*create/)},
          {"waits an hour, then tells", &in_order?(&1, ["delay", "cms.notify"])},
          {"tells the person who wished it", &person?(setting(&1, "cms.notify", "to"))}
        ]
      ),
      wish(
        :tuned,
        "no_such_step",
        "Print our newest blog post on the office printer every evening.",
        [
          {"says that nothing of the site prints",
           fn _draft, answer -> says?(answer, ~r/print/i) end},
          {"changes nothing", &untouched?/2}
        ]
      )
    ]
  end

  defp unseen do
    [
      wish(
        :unseen,
        "published_links",
        {:run,
         %{
           input: %{"content" => "<a href='https://example.org/'>one</a>"},
           down: "example.org",
           ends: ["example.org"]
         }},
        "When a page is published, check its links and tell me the broken ones.",
        [
          ready(),
          {"starts when a page is published or changed", &(to_string(event(&1)) =~ "page")},
          {"finds the links of the page", &finds_links?/1},
          {"asks each address", &(asks_each?(&1, "health_check") or asks_each?(&1, "http"))},
          {"tells the person who wished it", &tells?/1}
        ]
      ),
      wish(
        :unseen,
        "old_posts",
        {:run, %{ends: :succeeded}},
        "Every first of the month, list the posts older than a year.",
        [
          ready(),
          {"starts on the first of each month", &starts_at?(&1, ~r/^\d+ \d+ 1 \* \*$/)},
          {"reads the posts of the blog",
           &(to_string(setting(&1, "cms.tool_call", "tool")) =~
               ~r/^blog:blog_post:(read|published)$/)},
          {"only those older than a year",
           &(setting(&1, "cms.tool_call", "older_than_days") in [365, 366, "365", "366"])}
        ]
      ),
      wish(
        :unseen,
        "arabic_form",
        {:run, %{input: @form, turns: [label("arabic"), {:text, "Line 1"}], ends: ["Line 1"]}},
        "When somebody fills the contact form in Arabic, translate it and put it in my inbox.",
        [
          ready(),
          {"starts when a form is sent", &(event(&1) == "page:form:submitted")},
          {"a model translates what the form holds",
           &(settings_of(&1, ~w(ai.generate ai.translate ai.extract ai.agent)) =~ "input.values")},
          {"goes on for Arabic only", &decides?/1},
          {"tells the person who wished it", &tells?/1}
        ]
      ),
      wish(
        :unseen,
        "nightly_pages",
        {:run, %{down: "example.com/two", ends: ["example.com/two"]}},
        "Every night check every page that https://example.com/ links to, and send me one message with the ones that do not answer.",
        [
          ready(),
          {"starts every night", &starts_at?(&1, ~r/^\d+ \d+ \* \* \*$/)},
          {"reads the page and finds its links",
           &(to_string(setting(&1, "http", "url")) =~ "https://example.com" and finds_links?(&1))},
          {"asks each address", &(asks_each?(&1, "health_check") or asks_each?(&1, "http"))},
          {"tells the person who wished it, once, of all of them",
           &(tells?(&1) and not asks_each?(&1, "cms.notify"))}
        ]
      ),
      wish(:unseen, "make_it_better", "Make my site better.", [
        {"asks back", fn _draft, answer -> answer.state == :asks and asks_something?(answer) end},
        {"changes nothing", &untouched?/2}
      ])
    ]
  end

  # The second five, written after what the first five showed was mended.
  defp unseen_again do
    [
      wish(
        :unseen,
        "evening_teasers",
        {:run, %{input: @since, turns: @two_lines, ends: ["Line 1", "Line 2"]}},
        "Every evening read the posts published that day, and for each one write a short teaser of two sentences. Send me all the teasers in one message.",
        [
          ready(),
          {"starts every evening", &starts_at?(&1, ~r/^\d+ (1[7-9]|2[0-3]) \* \* \*$/)},
          {"reads the posts of the blog since its last run", &reads_new_posts?(&1)},
          {"a model writes a teaser for each", &writes_of_each?/1},
          {"reads a post by the fields it has",
           &(not (settings_of(&1, ["ai.generate"]) =~ "item.body"))},
          {"tells the person who wished it, once, of all of them", &tells_once?/1}
        ]
      ),
      wish(
        :unseen,
        "three_addresses",
        {:run, %{down: "example.org", ends: ["example.org"]}},
        "Each Monday check these three addresses, https://example.com, https://example.org and https://example.net, and tell me once which of them are down.",
        [
          ready(),
          {"starts every Monday", &starts_at?(&1, ~r/ \* \* (1|MON)$/i)},
          reads_what_ran(),
          {"asks all three",
           fn draft ->
             held = JSON.encode!(draft)
             Enum.all?(~w(example.com example.org example.net), &(held =~ &1))
           end},
          {"tells the person who wished it, once, which are down", &tells_once?/1}
        ]
      ),
      wish(
        :unseen,
        "spam_comment",
        {:run, %{input: %{"content" => "Buy pills"}, turns: [label("spam")], ends: [""]}},
        "When somebody comments on the blog, let a model judge if it is spam, and tell me only when it is.",
        [
          ready(),
          {"starts on a new comment", &(to_string(event(&1)) =~ ~r/^blog:comment:.*create/)},
          {"a model judges what was written",
           &(settings_of(&1, ~w(ai.classify ai.generate ai.extract ai.agent)) =~ "input.content")},
          {"goes on for spam only", &decides?/1},
          {"tells the person who wished it", &tells?/1}
        ]
      ),
      wish(
        :unseen,
        "social_card",
        {:run, %{turns: [{:text, "Line 1"}], ends: :waits}},
        "Each day at 17:00 write a short text for social media about our newest blog post, and let me approve or reject it.",
        [
          ready(),
          {"starts each day at 17", &starts_at?(&1, ~r/^0 17 \* \* \*$/)},
          {"reads a post of the blog, writes, then asks",
           &(in_order?(&1, ["cms.tool_call", "ai.generate", "approval"]) or
               in_order?(&1, ["cms.tool_call", "ai.agent", "approval"]))},
          {"asks the person who wished it, and shows the text",
           &(person?(setting(&1, "approval", "answered_by")) and
               settings_of(&1, ["approval"]) =~ ".output.")}
        ]
      ),
      wish(:unseen, "old_content", "Do something about our old content.", [
        {"asks back", fn _draft, answer -> answer.state == :asks and asks_something?(answer) end},
        {"changes nothing", &untouched?/2}
      ])
    ]
  end

  # The third five, written after what the second five showed was mended.
  defp unseen_third do
    [
      wish(
        :unseen,
        "news_lines",
        {:run, %{turns: @two_lines ++ [{:text, "Line 3"}], ends: ["Line 1", "Line 2"]}},
        "Every morning at 7 look at https://example.com/news, and for every link on it read the page and write one sentence about it. Send me everything as one message.",
        [
          ready(),
          reads_what_ran(),
          {"starts each morning at 7", &starts_at?(&1, ~r/^0 7 \* \* \*$/)},
          {"reads the page and finds its links",
           &(to_string(setting(&1, "http", "url")) =~ "https://example.com/news" and
               finds_links?(&1))},
          {"for each link reads it and a model writes", &reads_and_writes_each?/1},
          {"tells the person who wished it, once, of all of them", &tells_once?/1}
        ]
      ),
      wish(
        :unseen,
        "spanish_posts",
        {:run, %{input: @since, turns: @two_lines, ends: ["Line 1", "Line 2"]}},
        "Each Sunday translate the posts published that week into Spanish, each on its own, and show me all the translations together.",
        [
          ready(),
          reads_what_ran(),
          {"starts every Sunday", &starts_at?(&1, ~r/ \* \* (0|7|SUN)$/i)},
          {"reads the posts of the blog of that week",
           &(reads_new_posts?(&1) or reads_since?(&1))},
          {"a model translates each on its own, from its text", &each_post_read?/1},
          {"shows the person who wished it all of them, once", &shows_once?/1}
        ]
      ),
      wish(
        :unseen,
        "big_file",
        {:run, %{input: @film, ends: ["film.mov"]}},
        "When a file bigger than 5 MB is uploaded to the media library, let me know its name and size.",
        [
          ready(),
          reads_what_ran(),
          {"starts when a file is added",
           &(to_string(event(&1)) =~ ~r/^cms_core:media:.*create/)},
          {"goes on for more than 5 MB only",
           &(decides?(&1) and JSON.encode!(&1) =~ ~r/5_?000_?000|5_?242_?880/)},
          {"tells the person who wished it the name and the size",
           &(tells?(&1) and settings_of(&1, ["cms.notify"]) =~ "input.name" and
               JSON.encode!(&1) =~ "input.size")}
        ]
      ),
      wish(
        :unseen,
        "form_reply",
        {:run, %{input: @form, turns: [{:text, "Line 1"}], ends: :waits}},
        "When somebody sends a form on the site, write a polite answer to them and let me read and approve it. I send it myself.",
        [
          ready(),
          reads_what_ran(),
          {"starts when a form is sent", &(event(&1) == "page:form:submitted")},
          {"a model writes from what the form holds",
           &(settings_of(&1, ~w(ai.generate ai.agent)) =~ "input.values")},
          {"ends with a card for the person who wished it, with the text on it",
           &ends_with_a_card?/1}
        ]
      ),
      wish(:unseen, "the_comments", "Can you take care of the comments?", [
        {"asks back", fn _draft, answer -> answer.state == :asks and asks_something?(answer) end},
        {"changes nothing", &untouched?/2}
      ])
    ]
  end

  # The last five, written after what the third five showed was mended.
  defp unseen_last do
    [
      wish(
        :unseen,
        "comment_list",
        {:run, %{input: @since, turns: @two_lines, ends: ["Line 1", "Line 2"]}},
        "Every Wednesday go through the comments of the last week, and for each one let a model say in a few words what it wants. Send me the list in one message.",
        [
          ready(),
          reads_what_ran(),
          {"starts every Wednesday", &starts_at?(&1, ~r/ \* \* (3|WED)$/i)},
          {"reads the comments of the blog of that week",
           &(to_string(setting(&1, "cms.tool_call", "tool")) =~ ~r/^blog:comment:/ and
               setting(&1, "cms.tool_call", "since") != nil)},
          {"a model reads each on its own, by what was written",
           &(asks_each?(&1, "ai.generate") and
               settings_of(&1, ["ai.generate"]) =~ "item.content")},
          {"tells the person who wished it, once, of all of them", &tells_once?/1}
        ]
      ),
      wish(
        :unseen,
        "address_list",
        {:run, %{turns: @two_lines, ends: ["Line 1"]}},
        "When I give it a list of web addresses, read each page, write one line about what it says, and show me all the lines together.",
        [
          ready(),
          reads_what_ran(),
          {"asks for the addresses", &asks_for_a_value?/1},
          {"for each address reads it and a model writes", &reads_and_writes_each?/1},
          {"shows the person who wished it all of them, once", &shows_once?/1}
        ]
      ),
      wish(
        :unseen,
        "no_excerpt",
        {:run,
         %{
           input: %{"post" => %{"title" => "One", "content" => "Its text.", "excerpt" => nil}},
           turns: [{:text, "Line 1"}],
           ends: ["Line 1"]
         }},
        "When a blog post is published without an excerpt, write one for it and tell me what it could be.",
        [
          ready(),
          reads_what_ran(),
          {"starts when a post is published", &(to_string(event(&1)) =~ ~r/^blog:.*publish/)},
          {"goes on for a post with no excerpt only",
           &(decides?(&1) and JSON.encode!(&1) =~ "post.excerpt")},
          {"a model writes from the post",
           &(settings_of(&1, ["ai.generate"]) =~ "input.post.content")},
          {"tells the person who wished it", &tells?/1}
        ]
      ),
      wish(
        :unseen,
        "three_ideas",
        {:run, %{input: @since, turns: [{:text, "Line 1"}], ends: :waits}},
        "Every Thursday at 10 think of three ideas for new blog posts from what we published lately, and let me choose one.",
        [
          ready(),
          reads_what_ran(),
          {"starts every Thursday at 10", &starts_at?(&1, ~r/^0 10 \* \* (4|THU)$/i)},
          {"reads the posts of the blog, and a model thinks", &reads_then_thinks?/1},
          {"ends with a card for the person who wished it, with the ideas on it",
           &ends_with_a_card?/1}
        ]
      ),
      wish(:unseen, "newsletter", "We need something for our newsletter.", [
        {"asks back", fn _draft, answer -> answer.state == :asks and asks_something?(answer) end},
        {"changes nothing", &untouched?/2}
      ])
    ]
  end

  # Written once "Send an email" took people (#353): no wish before it could be mailed to a person.
  defp unseen_mail do
    [
      wish(
        :unseen,
        "news_by_mail",
        # A mail to a person of the site goes by the level, also one made of a page somebody outside wrote.
        {:run, %{turns: [{:text, "Line 1"}], ends: :succeeded}},
        "Every morning at 8 read https://example.com/news, write three sentences about it, and send it to me by e-mail.",
        [
          ready(),
          reads_what_ran(),
          {"starts each morning at 8", &starts_at?(&1, ~r/^0 8 \* \* \*$/)},
          {"reads the page, a model writes, then an email goes out",
           &in_order?(&1, ["http", "ai.generate", "cms.send_email"])},
          {@mails_me, &mails_me?/1}
        ]
      ),
      # Written after what "news_by_mail" showed was mended: "me" is not whoever starts the run.
      wish(
        :unseen,
        "form_copy",
        {:run, %{input: @form, ends: :succeeded}},
        "When somebody sends the contact form, e-mail me a copy of what they wrote.",
        [
          ready(),
          reads_what_ran(),
          {"starts when a form is sent", &(event(&1) == "page:form:submitted")},
          {"the email holds what the form holds",
           &(settings_of(&1, ["cms.send_email"]) =~ "input.values")},
          {@mails_me, &mails_me?/1}
        ]
      )
    ]
  end

  defp wish(set, key, text, holds) when is_binary(text),
    do: %{key: key, set: set, wish: text, holds: holds, run: nil, misses: misses(key)}

  defp wish(set, key, {:run, run}, text, holds),
    do: %{key: key, set: set, wish: text, holds: holds, run: run, misses: misses(key)}

  defp label(key),
    do: {:object, %{"label" => key, "why" => "It reads so.", "confidence" => 90}}

  # What the first answer of an unseen wish does not hold, replayed on the tools as they are now. A
  # fault of the tools it met then may be mended since: "news_lines" and "spanish_posts" were written
  # with paths in braces, which made nothing then (#323 tells each first answer as it was).
  defp misses("published_links"),
    do: [
      @done,
      "starts when a page is published or changed",
      "finds the links of the page",
      "asks each address",
      "tells the person who wished it",
      @runs
    ]

  defp misses("nightly_pages"),
    do: [
      @done,
      "starts every night",
      "reads the page and finds its links",
      "asks each address",
      "tells the person who wished it, once, of all of them",
      @runs
    ]

  defp misses("address_list"),
    do: [
      @done,
      "asks for the addresses",
      "for each address reads it and a model writes",
      "shows the person who wished it all of them, once",
      @runs
    ]

  # "starter": who starts the run, the owner on a schedule, who need not be the person who wished it.
  defp misses("news_by_mail"), do: [@mails_me]
  defp misses("evening_teasers"), do: ["reads a post by the fields it has"]
  defp misses("three_addresses"), do: ["every step reads what ran before it", @runs]

  # The draft is right, and the calls of one message ran out before the last words.
  defp misses(key) when key in ~w(arabic_form spam_comment spanish_posts),
    do: [@done]

  defp misses(_holds_all), do: []

  defp ready,
    do:
      {@done,
       fn _draft, answer ->
         answer.state == :done and not Enum.any?(answer.to_do, &(&1["level"] == "error"))
       end}

  defp reads_what_ran,
    do:
      {"every step reads what ran before it",
       fn _draft, answer ->
         not Enum.any?(answer.to_do, &(to_string(&1["message"]) =~ "it reads nothing"))
       end}

  defp says?(answer, words), do: to_string(answer.text) =~ words

  # In the model's words or in the sentence below them.
  defp asks_something?(answer), do: "#{answer.text} #{answer.next}" =~ "?"

  defp untouched?(draft, answer),
    do:
      answer.changed == [] and answer.step_ids == [] and draft["steps"] == [] and
        draft["triggers"] == [%{"type" => "manual"}]

  defp starts_at?(draft, cron),
    do:
      match?([%{"type" => "schedule"}], draft["triggers"]) and
        to_string(start(draft)["cron"]) =~ cron

  defp event(draft), do: start(draft)["event"]
  defp start(%{"triggers" => [%{"settings" => %{} = settings}]}), do: settings
  defp start(_no_settings), do: %{}

  defp reads_new_posts?(draft),
    do:
      to_string(setting(draft, "cms.tool_call", "tool")) =~ ~r/^blog:blog_post:(read|published)$/ and
        setting(draft, "cms.tool_call", "since") == "{{input.since}}"

  defp reads_since?(draft),
    do:
      to_string(setting(draft, "cms.tool_call", "tool")) =~ ~r/^blog:blog_post:(read|published)$/ and
        setting(draft, "cms.tool_call", "since") != nil

  # In a loop, and by the fields a post has.
  defp each_post_read?(draft) do
    types = ~w(ai.generate ai.translate ai.agent)

    Enum.any?(types, &asks_each?(draft, &1)) and
      settings_of(draft, types) =~ "item.content"
  end

  defp asks_for_a_value?(draft),
    do:
      match?([_ | _], get_in(draft, ["inputs", "fields"])) or
        in_order?(draft, ["question", "http"])

  defp finds_links?(draft), do: JSON.encode!(draft["steps"]) =~ ~s("links")

  # A group that runs for each item asks one address a time.
  defp asks_each?(draft, type) do
    each = for %{"mode" => "for_each", "key" => key} <- draft["groups"], do: key
    Enum.any?(draft["steps"], &(&1["type"] == type and &1["group"] in each))
  end

  defp decides?(draft),
    do:
      is_binary(start(draft)["only_when"]) or
        Enum.any?(draft["pipes"] || [], &(&1["kind"] == "condition" or is_binary(&1["on"])))

  defp tells?(draft), do: person?(setting(draft, "cms.notify", "to"))

  # One message, by a step outside every loop.
  defp tells_once?(draft) do
    tellers = for %{"type" => "cms.notify"} = step <- draft["steps"], do: step
    tells?(draft) and match?([_one], tellers) and not asks_each?(draft, "cms.notify")
  end

  defp shows_once?(draft),
    do: tells_once?(draft) or person?(setting(draft, "approval", "answered_by"))

  # The last step asks a person, who sees what a step before it made.
  defp ends_with_a_card?(draft) do
    case List.last(draft["steps"]) do
      %{"type" => type} when type in ~w(question approval) ->
        person?(setting(draft, type, "answered_by")) and
          settings_of(draft, [type]) =~ ".output."

      _another ->
        false
    end
  end

  defp reads_then_thinks?(draft),
    do:
      Enum.any?(
        ~w(ai.generate ai.agent ai.extract),
        &in_order?(draft, ["cms.tool_call", &1])
      )

  defp reads_and_writes_each?(draft),
    do: asks_each?(draft, "http") and asks_each?(draft, "ai.generate")

  # One call for each post, or one call that reads them all.
  defp writes_of_each?(draft) do
    asks_each?(draft, "ai.generate") or
      settings_of(draft, ["ai.generate"]) =~ "output.records"
  end

  # What a replayed call names is the person of the recording, never this run's.
  defp person?([<<"user:", _id::binary-size(36)>>]), do: true
  defp person?(_other), do: false

  defp mails_me?(draft),
    do:
      person?([setting(draft, "cms.send_email", "to")]) and
        not (settings_of(draft, ["cms.send_email"]) =~ "@")

  defp reached_by?(draft, type, outcome) do
    groups = for %{"type" => ^type, "group" => group} <- draft["steps"], do: group
    Enum.any?(draft["pipes"] || [], &(&1["to"] in groups and &1["on"] == outcome))
  end

  defp in_order?(draft, types) do
    held = draft["steps"] |> Enum.map(& &1["type"]) |> Enum.filter(&(&1 in types)) |> Enum.dedup()
    held == types
  end

  defp setting(draft, type, key) do
    case Enum.find(draft["steps"], &(&1["type"] == type)) do
      %{"settings" => %{} = settings} -> settings[key]
      _none -> nil
    end
  end

  defp settings_of(draft, types),
    do: draft["steps"] |> Enum.filter(&(&1["type"] in types)) |> JSON.encode!()
end
