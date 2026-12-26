# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelAccountStep do
  @moduledoc """
  One step of a chat account's life (`MishkaAutomation.ChannelAccount`), named by `step:`.

  | `step:` | When | What it does |
  |---|---|---|
  | `:connect` | | an address of its own and the secrets the site makes |
  | `:check` | connecting, at a `:fields` step | builds what was typed with the platform's settings, asks the platform who it is (`c:MishkaAutomation.Channels.Platform.check/1`), and only then seals it. A guide with no `:auto` step is set up here too |
  | `:set_up` | connecting, at an `:auto` step | `c:MishkaAutomation.Channels.Platform.setup/1` |
  | `:next` | connecting, its step done | one step on; after the last one it is connected |
  | `:back` | connecting, not at the first | one step back, and what was found there is asked again |
  | `:listen` | not disconnected | the way it listens; the platform is told when it was set up before |
  | `:start_over` | any but connected or paused | the first step again, with new secrets of the site's own; what was typed is gone |
  | `:pause`, `:resume` | connected or failing, paused or failing | holds it; turns it on and has what was kept told and sent |
  | `:disconnect` | any but disconnected | the platform is told (`c:MishkaAutomation.Channels.Platform.teardown/1`) and every secret is removed, whatever it answers; its rooms are kept for 30 days |

  The platform is asked before the transaction, never inside it. The write holds only while the
  account is still at the step it was read at, so two tabs never do one step twice.

  A refused value is an error at `[:values]` with the field's name, a sentence of the platform.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias Ash.Changeset
  alias Ash.Error.Changes.{InvalidArgument, InvalidAttribute}
  alias MishkaAutomation.{ChannelEvent, ChannelSocket, Plugins}
  alias MishkaAutomation.Channels.{Accounts, Outbox, Secrets}
  alias MishkaCmsCore.Localized

  @engine %{private: %{ash_oban?: true}}

  @impl true
  def change(changeset, [step: :connect], _context) do
    case Plugins.fetch(:platforms, Changeset.get_attribute(changeset, :platform)) do
      {:ok, platform} ->
        Changeset.force_change_attributes(changeset, %{
          token: Secrets.new(),
          sealed_secrets: made(platform)
        })

      :error ->
        refuse(changeset, gettext("This chat platform is not here."))
    end
  end

  def change(%{data: account} = changeset, [step: step], context) do
    case turn(step, account) do
      :ok ->
        changeset
        |> Changeset.filter(Ash.Expr.expr(state == ^account.state and step == ^account.step))
        |> Changeset.before_transaction(&act(&1, step, context.actor))
        |> unstopped(step)
        |> after_it(step)

      {:error, sentence} ->
        refuse(changeset, sentence)
    end
  end

  # What a state allows.
  defp turn(step, %{state: :connecting}) when step in [:check, :set_up, :next, :back], do: :ok
  defp turn(:listen, %{state: state}) when state != :disconnected, do: :ok
  defp turn(:start_over, %{state: state}) when state not in [:connected, :paused], do: :ok
  defp turn(:pause, %{state: state}) when state in [:connected, :failing], do: :ok
  defp turn(:resume, %{state: state}) when state in [:paused, :failing], do: :ok
  defp turn(:disconnect, %{state: state}) when state != :disconnected, do: :ok

  defp turn(_step, _account),
    do: {:error, gettext("This account is not at that step any more. Look at the page again.")}

  # A connection that had stopped may be tried again.
  defp unstopped(changeset, step)
       when step in [:next, :listen, :start_over, :resume, :disconnect] do
    Changeset.after_action(changeset, fn _changeset, account ->
      ChannelSocket
      |> Ash.Query.for_read(:engine_read, %{}, tenant: account.site_id, context: @engine)
      |> Ash.Query.filter(account_id == ^account.id and state == :stopped)
      |> Ash.bulk_destroy!(:reset, %{},
        tenant: account.site_id,
        context: @engine,
        strategy: :atomic
      )

      {:ok, account}
    end)
  end

  defp unstopped(changeset, _step), do: changeset

  # What waited goes on at once: an account turned on, or connected again after it had ended.
  defp after_it(changeset, step) when step in [:resume, :next] do
    Changeset.after_transaction(changeset, fn
      _changeset, {:ok, %{state: :connected} = account} ->
        AshOban.schedule(ChannelEvent, :tell)
        Outbox.go_on(account)
        {:ok, account}

      _changeset, answer ->
        answer
    end)
  end

  defp after_it(changeset, _step), do: changeset

  defp act(%Changeset{valid?: false} = changeset, _step, _actor), do: changeset

  defp act(changeset, :pause, _actor),
    do: put(changeset, state: :paused, paused_at: DateTime.utc_now(), why: why(changeset))

  defp act(changeset, :resume, _actor),
    do: put(changeset, state: :connected, paused_at: nil, why: nil, failure: nil, refusals: 0)

  defp act(%{data: account} = changeset, step, actor) do
    case Accounts.platform(account) do
      {:ok, platform} -> act(changeset, step, actor, platform)
      :error when step == :disconnect -> ended(changeset)
      :error -> refuse(changeset, gettext("This chat platform is not here."))
    end
  end

  defp act(%{data: account} = changeset, :disconnect, _actor, platform) do
    if function_exported?(platform, :teardown, 1) and is_binary(account.sealed_secrets),
      do: account |> Accounts.value(platform, host(account)) |> platform.teardown()

    ended(changeset)
  end

  defp act(changeset, :start_over, _actor, platform),
    do:
      put(changeset,
        state: :connecting,
        step: 0,
        found: %{},
        hints: %{},
        settings: %{},
        failure: nil,
        paused_at: nil,
        heard_at: nil,
        shaken_at: nil,
        why: nil,
        ended_at: nil,
        sealed_secrets: made(platform)
      )

  defp act(%{data: account} = changeset, step, actor, platform) do
    host = host(account)
    guide = Accounts.guide(account, platform, host)
    act(changeset, step, actor, platform, %{host: host, guide: guide, at: at(guide, account)})
  end

  defp act(changeset, :back, _actor, _platform, %{guide: guide}) do
    case changeset.data.step do
      0 -> changeset
      step -> changeset |> put(step: step - 1, found: kept(changeset, step - 1)) |> waits(guide)
    end
  end

  defp act(%{data: account} = changeset, :next, actor, _platform, %{guide: guide, at: at}) do
    case {ready?(at, account), account.step + 1 >= length(guide.steps)} do
      {false, _last?} ->
        refuse(changeset, gettext("This step is not done yet."))

      {true, false} ->
        put(changeset, step: account.step + 1)

      {true, true} ->
        put(changeset,
          state: :connected,
          step: account.step + 1,
          connected_at: DateTime.utc_now(),
          connected_by_id: actor && actor.id,
          failure: nil,
          refusals: 0
        )
    end
  end

  defp act(changeset, :set_up, _actor, platform, %{at: %{kind: :auto}, host: host}) do
    case changeset.data |> Accounts.value(platform, host) |> platform.setup() do
      {:ok, said} -> found(changeset, said)
      {:error, sentence} -> refuse(changeset, sentence)
    end
  end

  defp act(changeset, :check, _actor, platform, %{at: %{kind: :fields} = at} = ctx) do
    typed = typed(at.fields, Changeset.get_argument(changeset, :values))

    with {:ok, built} <- built(platform.info().settings, typed),
         {:ok, asked} <- asked(changeset, platform, typed, built),
         {:ok, who} <- asked |> Accounts.value(platform, ctx.host) |> platform.check(),
         :ok <- same(changeset.data, who),
         {:ok, more} <- setup_with(ctx.guide, platform, asked, ctx.host) do
      changeset
      |> put(
        name: who.name,
        external_id: who.external_id,
        settings: asked.settings,
        sealed_secrets: asked.sealed_secrets,
        hints: Map.new(typed, fn {key, value} -> {key, Secrets.hint(value)} end)
      )
      |> found(who.found ++ more)
    else
      {:error, errors} when is_list(errors) -> refuse_values(changeset, errors)
      {:error, sentence} -> refuse_values(changeset, [{first(platform, at), sentence}])
    end
  end

  defp act(%{data: account} = changeset, :listen, _actor, platform, %{guide: guide, host: host}) do
    way = Changeset.get_argument(changeset, :way)

    case Enum.any?(guide.ways, &(&1.key == way)) do
      false -> refuse(changeset, gettext("This platform has no such way to listen."))
      true -> changeset |> put(way: way) |> tell(%{account | way: way}, platform, guide, host)
    end
  end

  defp act(changeset, _step, _actor, _platform, _ctx),
    do: refuse(changeset, gettext("This step is not done yet."))

  # A changed way is told to the platform only once it knows the address.
  defp tell(changeset, account, platform, guide, host) do
    with true <- set_up?(account, guide),
         {:error, sentence} <- account |> Accounts.value(platform, host) |> platform.setup() do
      refuse(changeset, sentence)
    else
      _told_or_not_yet -> changeset
    end
  end

  defp set_up?(%{state: :connecting} = account, guide),
    do: account |> setup_step(guide) |> then(&is_map_key(account.found, to_string(&1)))

  defp set_up?(_connected, _guide), do: true

  defp setup_step(_account, guide),
    do:
      Enum.find_index(guide.steps, &(&1.kind == :auto)) ||
        Enum.find_index(guide.steps, &(&1.kind == :fields))

  defp setup_with(guide, platform, asked, host) do
    case Enum.any?(guide.steps, &(&1.kind == :auto)) do
      true -> {:ok, []}
      false -> asked |> Accounts.value(platform, host) |> platform.setup()
    end
  end

  defp typed(fields, values) do
    Map.new(fields, fn %{key: key} ->
      {key, values |> Map.get(key) |> to_string() |> String.trim()}
    end)
  end

  defp built(settings, typed) do
    case settings.builder(
           Map.new(typed, fn {key, value} -> {String.to_existing_atom(key), value} end)
         ) do
      {:ok, built} ->
        {:ok, built}

      {:error, errors} ->
        {:error, errors |> List.wrap() |> Enum.flat_map(&refused/1) |> Enum.uniq_by(&elem(&1, 0))}
    end
  end

  defp refused(%{fields: fields, message: message}),
    do: Enum.map(fields, &{to_string(&1), message})

  defp refused(%{field: field, message: message}), do: [{to_string(field), message}]

  # The account as it would be saved, so the platform is asked with what was typed.
  defp asked(%{data: account}, platform, typed, built) do
    info = platform.info()
    secrets = Map.take(Map.from_struct(built), info.secrets)
    made = Secrets.open(account.sealed_secrets, info.makes)

    open =
      typed
      |> Map.keys()
      |> Enum.reject(&(String.to_existing_atom(&1) in info.secrets))
      |> Map.new(&{&1, Map.fetch!(built, String.to_existing_atom(&1))})

    {:ok, %{account | settings: open, sealed_secrets: Secrets.seal(Map.merge(made, secrets))}}
  end

  defp same(%{external_id: known}, %{external_id: id}) when known in [nil, id], do: :ok

  defp same(%{name: name}, _another),
    do:
      {:error,
       gettext("This belongs to another account, not to {$name}. Connect it as a new one.",
         name: name
       )}

  defp first(platform, %{fields: [first | _rest] = fields}) do
    secrets = Enum.map(platform.info().secrets, &to_string/1)
    Enum.find(fields, first, &(&1.key in secrets)).key
  end

  @doc "Whether the step `at` of a guide is done for `account`, so its person may go on."
  @spec ready?(struct() | nil, MishkaAutomation.ChannelAccount.t()) :: boolean()
  def ready?(%{kind: kind}, _account) when kind in [:ack, :rooms], do: true
  def ready?(%{kind: :wait, waits_for: :handshake}, account), do: not is_nil(account.shaken_at)
  def ready?(%{kind: :wait}, account), do: not is_nil(account.heard_at)
  def ready?(%{kind: _asked}, account), do: is_map_key(account.found, to_string(account.step))
  def ready?(nil, _account), do: false

  defp at(guide, account), do: Enum.at(guide.steps, account.step)

  defp waits(changeset, guide) do
    case Enum.at(guide.steps, Changeset.get_attribute(changeset, :step)) do
      %{kind: :wait} -> put(changeset, heard_at: nil, shaken_at: nil)
      _another -> changeset
    end
  end

  defp kept(%{data: account}, step),
    do: Map.filter(account.found, fn {at, _said} -> String.to_integer(at) < step end)

  # Kept words have no bidi marks round a name (`MishkaCmsCore.Localized.unmark/1`).
  defp found(%{data: account} = changeset, said) do
    plain = Enum.map(said, &Localized.unmark/1)
    put(changeset, found: Map.put(account.found, to_string(account.step), plain))
  end

  defp ended(changeset),
    do:
      put(changeset,
        state: :disconnected,
        step: 0,
        found: %{},
        hints: %{},
        failure: nil,
        paused_at: nil,
        why: why(changeset),
        ended_at: DateTime.utc_now(),
        sealed_secrets: nil
      )

  defp why(changeset), do: Changeset.get_argument(changeset, :why)

  defp made(platform),
    do: platform.info().makes |> Map.new(&{&1, Secrets.new()}) |> Secrets.seal()

  defp host(account), do: Accounts.host(account.site_id)

  defp put(changeset, attrs), do: Changeset.force_change_attributes(changeset, Map.new(attrs))

  defp refuse(changeset, sentence),
    do:
      Changeset.add_error(
        changeset,
        InvalidAttribute.exception(field: :step, message: sentence)
      )

  defp refuse_values(changeset, errors) do
    Changeset.add_error(
      changeset,
      Enum.map(errors, fn {key, sentence} ->
        InvalidArgument.exception(field: key, message: sentence, path: [:values])
      end)
    )
  end
end
