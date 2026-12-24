# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Proofreader.English do
  @moduledoc """
  The core's proofreader of English (`en`). It knows the common misspellings of a short list, a word
  written twice, "could of" for "could have", "a" before a vowel's sound and "an" before a
  consonant's, and a space before a comma or a full stop. It has no dictionary, so it is silent about
  a word it does not know: a name or a product is never a mistake, and a rare misspelling is missed.
  """

  use MishkaAutomation.Evals.Proofreader,
    key: "en",
    label: "English",
    summary: "Knows common misspellings, doubled words, a and an, and spaces before commas.",
    language: "en"

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  # wrong:right, a space written as "_".
  @misspelled ~w(
    abscence:absence accidently:accidentally accomodate:accommodate accross:across
    acheive:achieve acheived:achieved acknowlege:acknowledge acommodate:accommodate
    acquaintence:acquaintance adress:address adresses:addresses agressive:aggressive
    alltogether:altogether alot:a_lot amature:amateur anual:annual apparant:apparent
    apparantly:apparently appearence:appearance aquire:acquire arguement:argument
    assasination:assassination attatch:attach attatched:attached availible:available
    avaliable:available basicly:basically becasue:because becomming:becoming becuase:because
    begining:beginning beleive:believe beleived:believed belive:believe benifit:benefit
    benifits:benefits bizzare:bizarre buisness:business calender:calendar catagory:category
    cemetary:cemetery changable:changeable cheif:chief collegue:colleague collegues:colleagues
    comittee:committee comming:coming commitee:committee committment:commitment
    comparision:comparison compatable:compatible competance:competence completly:completely
    concensus:consensus concious:conscious conferance:conference confidance:confidence
    congradulations:congratulations consistant:consistent containes:contains
    continous:continuous controled:controlled convienient:convenient convinient:convenient
    copywrite:copyright correspondance:correspondence curiousity:curiosity decison:decision
    definate:definite definately:definitely definatly:definitely definitly:definitely
    dependance:dependence desparate:desperate develope:develop developement:development
    diffrent:different dilemna:dilemma dissapear:disappear dissapoint:disappoint
    dissapointed:disappointed embarass:embarrass embarassing:embarrassing enviroment:environment
    equiptment:equipment equivelant:equivalent excellant:excellent exercize:exercise
    existance:existence existant:existent experiance:experience explaination:explanation
    extention:extension extreem:extreme familar:familiar finaly:finally flourescent:fluorescent
    foriegn:foreign forseeable:foreseeable fourty:forty foward:forward freind:friend
    freinds:friends fullfil:fulfil futher:further garantee:guarantee gaurantee:guarantee
    goverment:government gramatical:grammatical grammer:grammar gratefull:grateful
    greatful:grateful guage:gauge guidence:guidance happend:happened harrass:harass
    harrassment:harassment heigth:height heirarchy:hierarchy higest:highest honourary:honorary
    hygeine:hygiene idenity:identity ignorence:ignorance imediate:immediate
    imediately:immediately immediatly:immediately incidently:incidentally
    independant:independent indispensible:indispensable infomation:information
    informations:information innoculate:inoculate inteligence:intelligence interupt:interrupt
    intresting:interesting irresistable:irresistible knowledgable:knowledgeable
    knowlege:knowledge lenght:length liason:liaison libary:library lisence:licence
    maintainance:maintenance maintenence:maintenance managment:management manuever:manoeuvre
    medeval:medieval millenium:millennium miniscule:minuscule mispell:misspell
    mispelled:misspelled monestary:monastery neccesary:necessary neccessary:necessary
    necesary:necessary necessery:necessary nieghbour:neighbour noticable:noticeable
    ocasion:occasion occassion:occasion occassionally:occasionally occured:occurred
    occurence:occurrence occuring:occurring occurrance:occurrence offical:official ommit:omit
    ommited:omitted oportunity:opportunity oppurtunity:opportunity optomistic:optimistic
    orignal:original paralel:parallel parliment:parliament particulary:particularly
    pasttime:pastime peice:piece peices:pieces percieve:perceive performence:performance
    permanant:permanent persistant:persistent personel:personnel posession:possession
    possable:possible possesion:possession potatos:potatoes preceeding:preceding
    preferance:preference prefered:preferred presance:presence privelege:privilege
    privilage:privilege probaly:probably proffesional:professional proffessor:professor
    promiss:promise pronounciation:pronunciation propoganda:propaganda publically:publicly
    quantaty:quantity questionaire:questionnaire realy:really reccomend:recommend
    reccomended:recommended reciept:receipt recieve:receive recieved:received
    recieving:receiving recomend:recommend recomended:recommended refered:referred
    refering:referring relevent:relevant religous:religious remeber:remember repetion:repetition
    resistence:resistance responsability:responsibility responsable:responsible
    restaraunt:restaurant resturant:restaurant rythm:rhythm saftey:safety scedule:schedule
    seperate:separate seperated:separated seperately:separately sieze:seize similer:similar
    similiar:similar sincerly:sincerely speach:speech succesful:successful
    successfull:successful successfuly:successfully sucess:success sucessful:successful
    supercede:supersede suprise:surprise suprised:surprised teh:the tendancy:tendency
    thier:their threshhold:threshold tommorow:tomorrow tommorrow:tomorrow tomorow:tomorrow
    tounge:tongue truely:truly twelth:twelfth tyrany:tyranny underate:underrate
    unecessary:unnecessary unforseen:unforeseen unfortunatly:unfortunately
    unneccessary:unnecessary untill:until usefull:useful usualy:usually vaccuum:vacuum
    vegatarian:vegetarian vehical:vehicle visable:visible wich:which wierd:weird writen:written
    writting:writing yeild:yield
  )
              |> Map.new(fn pair ->
                [wrong, right] = String.split(pair, ":")
                {wrong, String.replace(right, "_", " ")}
              end)

  # Words that stand twice in a right sentence: "all that that means", "she had had enough".
  @twice ~w(that had is so very no bye ha blah)

  # A vowel's letter with a consonant's sound, and the other way round.
  @said_with_consonant ~r/^(?:uni(?!n|m)|use|usu|usa|ur[aeiou]|ut[ei]|eu|ew|one\b|once\b|ouija|u\b|u-)/
  @said_with_vowel ~r/^(?:hour|honest|honor|honour|heir)/

  @impl true
  def read(paragraph) do
    text = String.replace(paragraph, ~r{(?:https?://|www\.)\S+|\S+@\S+}u, " ")

    misspelled(text) ++ doubled(text) ++ of_for_have(text) ++ article(text) ++ spaced(text)
  end

  defp misspelled(text) do
    for [word] <- Regex.scan(~r/\b[a-z]+\b/iu, text),
        right = @misspelled[String.downcase(word)],
        uniq: true,
        do: wrong(word, cased(right, word))
  end

  defp cased(right, word) do
    if word =~ ~r/^\p{Lu}/u, do: String.capitalize(right), else: right
  end

  defp doubled(text) do
    for [found, word] <- Regex.scan(~r/\b(\p{L}{2,})\s+\1\b/iu, text),
        String.downcase(word) not in @twice and not name?(word),
        uniq: true,
        do: wrong(found, word)
  end

  # "Duran Duran", "Baden Baden": two names.
  defp name?(word), do: word =~ ~r/^\p{Lu}/u

  defp of_for_have(text) do
    for [found, word] <- Regex.scan(~r/\b(could|should|would|must|might)\s+of\b/iu, text),
        uniq: true,
        do: wrong(found, word <> " have")
  end

  defp article(text) do
    for [found, article, word] <- Regex.scan(~r/(?<![\w.'’-])(an?)\s+(\p{L}[\p{L}-]+)/u, text),
        right = right_article(article, word),
        uniq: true,
        do: wrong(found, "#{right} #{word}")
  end

  # Letters said one by one ("an SQL file", "a UI"), and names, are left to the writer.
  defp right_article(article, word) do
    lower = String.downcase(word)

    cond do
      String.slice(word, 0, 2) == String.upcase(String.slice(word, 0, 2)) -> nil
      article == "a" and vowel?(lower) -> "an"
      article == "an" and not vowel?(lower) and lower =~ ~r/^[b-df-gj-np-tv-z]/ -> "a"
      true -> nil
    end
  end

  defp vowel?(word),
    do:
      word =~ @said_with_vowel or
        (word =~ ~r/^[aeiou]/ and not (word =~ @said_with_consonant))

  defp spaced(text) do
    for [found, word, mark] <- Regex.scan(~r/(\p{L}+)\s+([,;]|\.(?=\s|$))/u, text),
        uniq: true,
        do: wrong(found, word <> mark)
  end

  defp wrong(found, right),
    do: %{
      found: found,
      said:
        plain("default", gettext_noop(~s("{$wrong}": write "{$right}")),
          wrong: found,
          right: right
        )
    }
end
