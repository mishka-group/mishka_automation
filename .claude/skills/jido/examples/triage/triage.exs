defmodule JidoSkill.Triage.TicketSubmitted do
  use Jido.Signal,
    type: "ticket.submitted",
    default_source: "/skill/tickets",
    schema: Jido.Joi.object(%{subject: Jido.Joi.string()})
end

defmodule JidoSkill.Triage.Normalize do
  alias Jido.Joi

  use Jido.Action,
    name: "normalize_ticket",
    schema: Joi.object(%{subject: Joi.string()}),
    output_schema: Joi.object(%{subject: Joi.string() |> Joi.min(1)})

  @impl true
  def run(%{subject: subject}, _context) do
    {:ok, %{subject: String.trim(subject)}}
  end
end

defmodule JidoSkill.Triage.Classify do
  alias Jido.Joi

  use Jido.Action,
    name: "classify_ticket",
    schema: Joi.object(%{subject: Joi.string() |> Joi.min(1)}),
    output_schema: Joi.object(%{subject: Joi.string(), priority: Joi.atom()})

  @impl true
  def run(%{subject: subject}, _context) do
    priority = if String.contains?(String.downcase(subject), "outage"), do: :urgent, else: :normal
    {:ok, %{subject: subject, priority: priority}}
  end
end

defmodule JidoSkill.Triage.Flow do
  alias Jido.Joi
  alias JidoSkill.Triage.{Classify, Normalize}

  use Jido.Flow,
    name: "triage_ticket",
    schema: Joi.object(%{subject: Joi.string()}),
    output_schema: Joi.object(%{ticket: Joi.map()})

  flow do
    step("normalize", action: Normalize, params: %{subject: input(:subject)})

    step("classify", action: Classify, params: %{subject: result("normalize", :subject)})

    output(%{ticket: result("classify")})
  end
end

defmodule JidoSkill.Triage.Desk do
  alias Jido.Joi

  use Jido.Agent, name: "triage_desk"

  state do
    schema(
      Joi.object(%{
        subject: Joi.string() |> Joi.default(""),
        priority: Joi.atom() |> Joi.default(:unassigned)
      })
    )
  end

  routes do
    signal_source("/skill/triage")

    route "ticket.submitted", JidoSkill.Triage.Flow do
      state(from: output(:ticket))
      reply("ticket.triaged", from: output(:ticket))
    end
  end
end
