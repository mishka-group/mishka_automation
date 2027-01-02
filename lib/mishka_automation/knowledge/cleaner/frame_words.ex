# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Cleaner.FrameWords do
  @moduledoc """
  The core cleaner `frame_words`: leaves out a paragraph, or a whole list, that is only words of a page's frame: "Skip to
  content", "Copy Markdown View Source", share buttons, a cookie or a newsletter line. Only a block that is nothing else
  goes, so a sentence that uses such a word stays, and so does a heading. The words are English, Spanish, French, German and
  Arabic; a frame in any other language is found by counting (`MishkaAutomation.Knowledge.Cleaner.EveryPage`).
  """
  use MishkaAutomation.Knowledge.Cleaner,
    key: "frame_words",
    label: "Words of the page's frame",
    summary: "Leaves out lines such as \"Skip to content\" and share buttons."

  use Gettext, backend: MishkaCmsCore.Gettext

  @longest 160

  @phrases [
             "skip to content|skip to main content|skip to main|skip navigation|skip to navigation|jump to content",
             "copy markdown|view source|copy link|copy page|copy url|copied|copy code|copy to clipboard|view as markdown",
             "view page source|edit this page(?: on github)?|edit on github|view on github|link to this (?:section|function|heading|type|module|callback|macro)",
             "share|share this(?: (?:article|post|page|story))?|share (?:on|via) [\\p{L}.]+(?: \\(opens in (?:a )?new (?:window|tab)\\))?|tweet|tweet this|pin it|print this page|email this",
             "subscribe|subscribe now|subscribe to our newsletter|sign up for our newsletter|join our newsletter|get the newsletter",
             "accept all(?: cookies)?|accept cookies|reject all(?: cookies)?|cookie settings|cookie preferences|manage (?:cookies|preferences)|only necessary cookies",
             "back to top|scroll to top|on this page|in this article|table of contents|was this (?:page|article) helpful\\??(?: yes)?(?: no)?|loading(?:\\.\\.\\.|…)?",
             "\\d{1,3} ?min(?:ute)?s?(?: read)|read more|continue reading|show more|see more|load more|previous(?: page)?|next(?: page)?|toggle (?:navigation|menu|theme|dark mode|sidebar)|open menu|close menu|menu|close",
             "advertisement|sponsored|log in|login|sign in|sign up|register|add to cart|add to basket|add to wishlist",
             "saltar al contenido|ir al contenido|compartir|suscr[ií]bete|aceptar(?: todas las cookies| todo)?|leer m[aá]s|volver arriba",
             "aller au contenu|passer au contenu|partager|s'abonner|accepter(?: tout| les cookies)?|lire la suite|haut de page",
             "zum inhalt(?: springen)?|teilen|abonnieren|alle akzeptieren|mehr lesen|nach oben",
             "تخطي إلى المحتوى|انتقل إلى المحتوى|مشاركة|شارك|اشترك الآن|اشترك|قبول الكل|اقرأ المزيد|العودة إلى الأعلى"
           ]
           |> Enum.join("|")

  @frame Regex.compile!("\\A(?:(?:#{@phrases})(?:[\\s·|•,/›»>←→↑*-]+|\\z))+\\z", "iu")
  @notice ~r/\A(?:we|this (?:web)?site|our (?:web)?site)(?: and our partners)? uses? cookies\b|\Aby (?:clicking|continuing)\b.{0,80}\bcookies\b|\Autilizamos cookies\b|\Anous utilisons des cookies\b|\Awir verwenden cookies\b|\Aنستخدم ملفات تعريف الارتباط/iu

  @impl true
  def clean(blocks, _context) do
    {dropped, kept} = Enum.split_with(blocks, &frame?/1)
    {:ok, kept, Enum.map(dropped, &%{block: &1, why: gettext_noop("Words of the page's frame")})}
  end

  defp frame?(%{type: :paragraph, text: text}), do: words?(text) or notice?(text)
  defp frame?(%{type: :list, items: items}), do: Enum.all?(items, &words?/1)
  defp frame?(_block), do: false

  defp words?(text), do: String.length(text) <= @longest and Regex.match?(@frame, text)
  defp notice?(text), do: String.length(text) <= @longest * 4 and Regex.match?(@notice, text)
end
