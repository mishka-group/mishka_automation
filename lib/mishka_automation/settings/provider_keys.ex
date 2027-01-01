# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ProviderKeys do
  @moduledoc """
  What the key window of one model provider's page saves (`MishkaAutomation.Settings.ProviderKeyForm`,
  #73, #264): a key sealed as a connection of the site (`MishkaAutomation.Connection`, of the kind
  `api_key`) and linked to the provider (`MishkaAutomation.ModelProviderKey`), so no provider row
  holds a secret.

    * **Add a key** and **Add an address** make the provider's row when the site has none of its
      kind yet (an address: whenever one is added, each provider under a name of its own), keep its address (with the wire, the address it embeds at, the extra headers and the session header) and
      whether runs that start by themselves may use it, seal the key, add the model named at the
      address, list the models its plugin offers when it has none yet, and start its conformance
      test (`MishkaAutomation.Settings.Providers.test/2`).
      A key the site already holds for the same host may be picked instead of pasting one
      (`held/2`, `held_for/2`): the provider is linked to that connection, and one new key then
      serves both.
    * **Replace the key** seals the new key into the provider's first key, with why in the
      connection's history, and tests it again. A key is only sent to the host it was typed for
      (`MishkaAutomation.AI.Auth.key/3`), so an address on another host asks for the key again. A provider whose first key was refused at its
      test is given a new key the same way, never a second connection. Moved to another host, a
      provider whose key another one uses too gets a connection of its own, so the other keeps its
      address and key.
    * **Add a second key** seals a key of its own name and links it after the others, with what
      it is used for (`spare`, `unattended`, `attended`).

  Every write runs as the person (`MishkaAutomation.Scope`), so the rows' policies and validations
  decide. What was typed is checked first and nothing is written while a field is refused:
  `{:error, [{field, sentence}]}`, each sentence for the form's own field. Then a typed key, and
  an address typed with or without one, is checked with the provider, one listing call on
  `"automation:models:key_check"` (`MishkaAutomation.Events.model_key_check/0`), at the address
  and on the wire it is for: a key the provider refused, an address inside the network that the
  host does not allow, or one nothing answers at, writes nothing and answers
  `{:error, {:key_refused, sentence}}`. An address replaced with no key typed is checked with the
  key it keeps. The key itself is never answered, logged or kept anywhere but sealed in its
  connection.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{
    Connection,
    Events,
    Model,
    ModelProvider,
    ModelProviderKey,
    Plugins,
    Scope
  }

  alias MishkaAutomation.Connection.{Address, Secret}
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.Settings.Providers
  alias MishkaInstaller.Event.Hook

  @shortest 12
  @longest 4096
  @uses %{"spare" => :spare, "unattended" => :unattended, "attended" => :attended}
  # A provider at an address a person types may run on the site's own server (`address?/1`).
  @context %{secret_noun: :key, secret_hosts: Address.itself()}

  @typedoc """
  What was saved: the provider's slug, the connection's name, whether its test started and whether
  its address gives no list of its models.
  """
  @type saved :: %{
          slug: String.t(),
          connection_name: String.t() | nil,
          tested: boolean(),
          unlisted: boolean()
        }

  @doc """
  Saves what the key window of the provider `typed.provider` (a slug of `site_id`, or the key of a
  kind it has none of) holds, as `actor`, by its `typed.face` (`"key"`, `"address"`, `"replace"`,
  `"second"`).
  """
  @spec save(map(), String.t() | nil, map()) ::
          {:ok, saved()}
          | {:error, [{atom(), String.t()}] | {:key_refused, String.t()} | term()}
  def save(_actor, nil, _typed),
    do: {:error, [{:key, gettext("A provider is one site's. Pick a site first.")}]}

  def save(actor, site_id, %{provider: id} = typed) do
    typed = with_held(typed, actor, site_id)

    with %{} = provider <- Providers.find(site_id, id) || {:error, :refused},
         [] <- refusals(typed, provider, site_id),
         {:ok, unlisted?} <- key_checked(site_id, provider, typed),
         {:ok, saved} <- written(actor, site_id, provider, typed) do
      {:ok, Map.put(saved, :unlisted, unlisted?)}
    else
      [_ | _] = refusals -> {:error, refusals}
      error -> error
    end
  end

  @doc """
  The connections of `site_id` a provider's key may be, as `actor` reads them, sorted by name: an API
  key or a token everyone on the site may use, that is not paused and has not ended. One query.
  """
  @spec held(map(), String.t() | nil) :: [Connection.t()]
  def held(_actor, nil), do: []

  def held(actor, site_id) do
    Connection
    |> Ash.Query.filter(kind in ["api_key", "bearer"] and who == :site)
    |> Ash.Query.filter(health not in [:paused, :ended])
    |> Ash.Query.select([:id, :name, :base_url, :site_id])
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(actor: actor, tenant: site_id, page: false)
  end

  @doc "Those of `held` (`held/2`) whose key may be sent to `address`: the ones of its host."
  @spec held_for([Connection.t()], String.t() | nil) :: [Connection.t()]
  def held_for(held, address) do
    case is_binary(address) and address?(address) do
      true -> Enum.reject(held, &match?({:error, :other_host, _}, Sign.address_of(&1, address)))
      false -> []
    end
  end

  # The connection picked in the window, read as the person: nil when none was, `:gone` when it may
  # not be used any more.
  defp with_held(%{face: "address", held_key: id} = typed, actor, site_id)
       when is_binary(id) and id not in ["", "new"] do
    found =
      actor |> held(site_id) |> held_for(blank(typed[:address])) |> Enum.find(&(&1.id == id))

    Map.put(typed, :held, found || :gone)
  end

  defp with_held(typed, _actor, _site_id), do: Map.put(typed, :held, nil)

  ## What was typed

  defp refusals(typed, provider, site_id) do
    [
      held_refusal(typed) || key_refusal(typed, provider),
      address_refusal(typed, provider),
      model_refusal(typed),
      why_refusal(typed),
      name_refusal(typed, provider, site_id)
    ]
    |> Enum.filter(&is_tuple/1)
  end

  defp held_refusal(%{held: :gone}),
    do:
      {:held_key,
       gettext("This key can't be used for this address now. Pick another, or paste one.")}

  defp held_refusal(_typed), do: nil

  defp key_refusal(%{held: %Connection{}}, _provider), do: nil

  defp key_refusal(%{face: face} = typed, provider) do
    field = key_field(provider, face)

    case key_said(blank(typed[field]) || moved(typed, provider), field, face) do
      nil -> nil
      sentence -> {field, sentence}
    end
  end

  defp key_said(:moved, _field, _face),
    do: gettext("The address is another one now. Paste its key again.")

  defp key_said(nil, :key, "replace"), do: gettext("Paste the new key.")
  defp key_said(nil, :key, _face), do: gettext("Paste the key.")
  defp key_said(nil, _address_key, _face), do: nil

  defp key_said(key, _field, _face) when byte_size(key) < @shortest,
    do: gettext("This looks too short for a key.")

  defp key_said(key, _field, _face) when byte_size(key) > @longest,
    do: gettext("This is too long for a key.")

  defp key_said(key, _field, _face), do: Secret.broken(key, :key, true)

  # An address on another host than the one the kept key was typed for: the key is typed again.
  defp moved(%{face: face} = typed, %{keys: [%{connection: %Connection{} = connection} | _rest]})
       when face in ["address", "replace"] do
    with address when is_binary(address) <- blank(typed[:address]),
         true <- address?(address),
         {:error, :other_host, _sentence} <- Sign.address_of(connection, address) do
      :moved
    else
      _same -> nil
    end
  end

  defp moved(_typed, _provider), do: nil

  # The window asks for an API key (`key`), or for a key only if the address needs one
  # (`address_key`) for a model you host; a second key is always an API key.
  @doc false
  @spec key_field(map(), String.t()) :: :key | :address_key
  def key_field(_provider, "second"), do: :key
  def key_field(%{needs: :address}, _face), do: :address_key
  def key_field(_provider, _face), do: :key

  defp typed_key(typed, provider), do: blank(typed[key_field(provider, typed.face)])

  defp address_refusal(%{face: face} = typed, provider) when face in ["address", "replace"] do
    case {addressed?(provider), blank(typed[:address])} do
      {false, _address} -> nil
      {true, nil} -> {:address, gettext("Type the address of your model.")}
      {true, address} -> if address?(address), do: nil, else: {:address, address_said()}
    end
  end

  defp address_refusal(_typed, _provider), do: nil

  defp address_said, do: gettext("An address that starts with https://, or http://localhost.")

  @doc "Whether `address` is one a provider may be at: https, or http on this computer."
  @spec address?(String.t()) :: boolean()
  def address?(address),
    do:
      Regex.match?(~r{^https://\S+$}, address) or
        Regex.match?(~r{^http://(localhost|127\.0\.0\.1)(:\d+)?(/\S*)?$}, address)

  defp model_refusal(%{face: "address"} = typed) do
    case blank(typed[:model]) do
      nil -> {:model, gettext("Type the name of the model at that address.")}
      _model -> nil
    end
  end

  defp model_refusal(_typed), do: nil

  defp why_refusal(%{face: "replace"} = typed) do
    case blank(typed[:why]) do
      nil -> {:why, gettext("Say why, in a few words. It is kept in the history.")}
      _why -> nil
    end
  end

  defp why_refusal(_typed), do: nil

  defp name_refusal(%{face: face} = typed, provider, site_id)
       when face == "second" or (face == "address" and is_nil(provider.row)) do
    case {face, blank(typed[:name])} do
      {"address", nil} -> unnamed(site_id, provider.name)
      {"second", nil} -> {:name, gettext("Give the key a name.")}
      {_face, name} -> (taken?(site_id, name, face) && {:name, taken_said(face)}) || nil
    end
  end

  defp name_refusal(_typed, _provider, _site_id), do: nil

  # With no name it takes its kind's, which only one of the site's providers may have.
  defp unnamed(site_id, name),
    do: (provider_named?(site_id, name) && {:name, gettext("Give this provider a name.")}) || nil

  defp taken_said("second"), do: gettext("A key with this name exists.")
  defp taken_said(_address), do: gettext("A provider or a key of this site has this name.")

  # A connection of the site with this name, whatever its case, or for a new provider another one.
  defp taken?(site_id, name, "address"),
    do: provider_named?(site_id, name) or taken?(site_id, name, "second")

  defp taken?(site_id, name, _second) do
    Connection
    |> Ash.Query.filter(fragment("lower(?)", name) == ^String.downcase(name))
    |> Ash.exists?(authorize?: false, tenant: site_id)
  end

  defp provider_named?(site_id, name) do
    ModelProvider
    |> Ash.Query.filter(fragment("lower(?)", name) == ^String.downcase(name))
    |> Ash.exists?(authorize?: false, tenant: site_id)
  end

  ## The key, checked with the provider

  # One listing call where the key will be used: the address and wire typed in the window, else
  # the row's, else its kind's. With no key typed (an address that needs none, or keeps its own)
  # the address is still checked; no plugin to check it leaves it to the conformance test.
  defp key_checked(site_id, provider, typed) do
    own = setup(typed, provider)
    row = provider.row || %{}
    base_url = Map.get(own, :base_url, Map.get(row, :base_url))

    data = %{
      kind: provider.kind,
      wire: Map.get(own, :wire, Map.get(row, :wire)),
      base_url: base_url,
      headers: Map.get(own, :headers, Map.get(row, :headers)) || %{},
      key: key_to_check(typed, site_id, provider, base_url),
      checked: nil
    }

    case Hook.call(Events.model_key_check(), data) do
      %{checked: {refused, sentence}} when refused in [:refused, :error] ->
        {:error, {:key_refused, sentence}}

      checked ->
        {:ok, checked[:listed?] == false}
    end
  end

  defp key_to_check(%{held: %Connection{} = held}, site_id, _provider, base_url),
    do: opened(site_id, held.name, base_url)

  defp key_to_check(typed, site_id, provider, base_url),
    do: typed_key(typed, provider) || kept_key(site_id, provider, base_url)

  # The key a provider keeps when its address is typed again on the same host: one read.
  defp kept_key(site_id, %{keys: [%{connection: %Connection{name: name}} | _rest]}, base_url),
    do: opened(site_id, name, base_url)

  defp kept_key(_site_id, _provider, _base_url), do: nil

  defp opened(site_id, name, base_url) do
    case Sign.for_model(site_id, to_string(name), base_url, Address.itself()) do
      {:ok, %{secret: secret}} -> secret
      {:error, _why, _sentence} -> nil
    end
  end

  ## The writes

  defp written(actor, site_id, provider, %{face: "second"} = typed) do
    key = typed_key(typed, provider)
    name = blank(typed.name)

    address = provider.row.base_url || provider.base_url

    with {:ok, connection} <- connection(actor, site_id, address, name, key),
         {:ok, _link} <- link(actor, site_id, provider.row, connection, use_of(typed)) do
      {:ok, %{slug: provider.id, connection_name: to_string(connection.name), tested: false}}
    end
  end

  defp written(actor, site_id, provider, typed) do
    key = typed_key(typed, provider)

    with {:ok, row} <- provider_row(actor, site_id, provider, typed),
         {:ok, name} <- sealed(actor, site_id, provider, row, key, typed),
         :ok <- address_model(actor, site_id, row, typed),
         :ok <- listed_models(actor, site_id, row) do
      tested? = test(actor, site_id, row)
      {:ok, %{slug: row.slug, connection_name: name, tested: tested?}}
    end
  end

  defp provider_row(actor, site_id, %{row: nil, kind: kind} = provider, typed) do
    params =
      typed
      |> setup(provider)
      |> Map.merge(%{kind: kind})
      |> put_name(typed)

    ModelProvider
    |> Scope.create(:create, params, actor, site_id)
    |> provider_refused()
  end

  defp provider_row(actor, _site_id, %{row: row} = provider, typed) do
    params = setup(typed, provider)

    case changed?(row, params) do
      false -> {:ok, row}
      true -> row |> Scope.update(:update, params, actor) |> provider_refused()
    end
  end

  defp changed?(row, params),
    do: Enum.any?(params, fn {name, value} -> Map.get(row, name) != value end)

  # What the provider's row keeps of the window: whether runs that start by themselves may use
  # it, and for a provider at an address of its own, the address, the wire, the address it embeds at
  # and the headers.
  defp setup(typed, provider) do
    unattended = typed[:unattended] != false

    case addressed?(provider) and typed.face in ["address", "replace"] do
      true ->
        %{
          unattended: unattended,
          base_url: blank(typed[:address]),
          embeds_url: blank(typed[:embeds_url]),
          headers: headers(typed[:headers]),
          session_header: blank(typed[:session_header])
        }
        |> put_wire(typed[:wire], provider)

      false ->
        %{unattended: unattended}
    end
  end

  defp put_name(params, typed) do
    case blank(typed[:name]) do
      nil -> params
      name -> Map.put(params, :name, name)
    end
  end

  defp put_wire(params, wire, provider) when is_binary(wire) and wire != "" do
    case Enum.find(provider.wires, &(to_string(&1) == wire)) do
      nil -> params
      atom -> Map.put(params, :wire, atom)
    end
  end

  defp put_wire(params, _wire, _provider), do: params

  defp headers(rows) when is_list(rows) do
    for row <- rows,
        row = Map.new(row, fn {key, value} -> {to_string(key), value} end),
        name = blank(row["name"]),
        is_binary(name),
        into: %{},
        do: {name, to_string(row["value"] || "")}
  end

  defp headers(_rows), do: %{}

  # The key sealed: into the provider's first key when it has one (a replaced key, or a new one
  # after the test refused the first), else as a new connection linked to it. No key typed (an
  # address that needs none) seals nothing, and a key the site holds is linked as it is.
  defp sealed(actor, site_id, _provider, row, _key, %{held: %Connection{} = held}) do
    with {:ok, _link} <- link(actor, site_id, row, held, :everything),
         do: {:ok, to_string(held.name)}
  end

  defp sealed(_actor, _site_id, _provider, _row, nil, _typed), do: {:ok, nil}

  defp sealed(actor, site_id, provider, row, key, typed) do
    case own_key(provider, row, site_id) do
      {:moved, first} ->
        with {:ok, name} <- new_key(actor, site_id, provider, row, key),
             :ok <- Scope.destroy(first, :remove, actor),
             do: {:ok, name}

      %Connection{} = connection ->
        params = %{
          secret: key,
          base_url: row.base_url || provider.base_url,
          reason: blank(typed[:why]) || gettext("A new key, given in its place.")
        }

        connection
        |> Scope.update(:update, params, actor, context: @context)
        |> key_refused(:key)
        |> case do
          {:ok, connection} -> {:ok, to_string(connection.name)}
          error -> error
        end

      nil ->
        new_key(actor, site_id, provider, row, key)
    end
  end

  defp new_key(actor, site_id, provider, row, key) do
    name = Providers.key_name(site_id, %{name: row.name})

    with {:ok, connection} <-
           connection(actor, site_id, row.base_url || provider.base_url, name, key),
         {:ok, _link} <- link(actor, site_id, row, connection, :everything) do
      {:ok, to_string(connection.name)}
    end
  end

  # The connection a new key of the provider goes into, nil when it has none. `{:moved, link}` when it
  # is on another host now and another provider sends that connection's key to the old one.
  defp own_key(%{keys: [%{connection: %Connection{} = connection} = first | _rest]}, row, site_id) do
    case moved?(connection, row.base_url) and shared?(connection, row, site_id) do
      true -> {:moved, first}
      false -> connection
    end
  end

  defp own_key(_provider, _row, _site_id), do: nil

  defp moved?(_connection, nil), do: false

  defp moved?(connection, address),
    do: match?({:error, :other_host, _sentence}, Sign.address_of(connection, address))

  defp shared?(connection, row, site_id) do
    ModelProviderKey
    |> Ash.Query.filter(connection_id == ^connection.id and provider_id != ^row.id)
    |> Ash.exists?(authorize?: false, tenant: site_id)
  end

  # The key's connection sends to the provider's address: the row's own (just made, for an
  # address), else its kind's.
  defp connection(actor, site_id, address, name, key) do
    params = %{name: name, kind: "api_key", secret: key, base_url: address}

    params = if Scope.master?(actor), do: Map.put(params, :site_id, site_id), else: params

    Connection
    |> Ash.Changeset.for_create(
      Scope.action(actor, :create),
      params,
      Scope.opts(actor, site_id) ++ [context: @context]
    )
    |> Ash.create()
    |> key_refused(:key)
  end

  defp link(actor, site_id, row, connection, use) do
    order =
      ModelProviderKey
      |> Ash.Query.filter(provider_id == ^row.id)
      |> Ash.count!(authorize?: false, tenant: site_id)

    ModelProviderKey
    |> Scope.create(
      :add,
      %{provider_id: row.id, connection_id: connection.id, use: use, order: order},
      actor,
      site_id
    )
    |> key_refused(:key)
  end

  defp use_of(typed), do: Map.get(@uses, typed[:use], :spare)

  # The model a person named at the address, unless the provider has it already.
  defp address_model(actor, site_id, row, %{face: "address"} = typed) do
    model_id = blank(typed.model)

    case row |> models_of() |> Ash.Query.filter(model_id == ^model_id) |> exists?(site_id) do
      true ->
        :ok

      false ->
        Model
        |> Scope.create(
          :add,
          %{provider_id: row.id, model_id: model_id, name: model_id, added_by_hand?: true},
          actor,
          site_id
        )
        |> case do
          {:ok, _model} -> :ok
          {:error, error} -> {:error, [{:model, first_sentence(error)}]}
        end
    end
  end

  defp address_model(_actor, _site_id, _row, _typed), do: :ok

  # "Listing its models": a provider with no model yet gets its plugin's current models (the
  # newest of each family); the rest wait in "Add a model", so its first test stays small.
  defp listed_models(actor, site_id, row) do
    with {:ok, module} <- Plugins.fetch(:model_providers, row.kind),
         false <- row |> models_of() |> exists?(site_id) do
      row
      |> ModelProvider.as_map()
      |> module.models()
      |> Enum.filter(&(Map.get(&1, :current?, true) == true))
      |> Enum.each(fn listed ->
        Model
        |> Scope.create(:add, %{provider_id: row.id, model_id: listed.id}, actor, site_id)
      end)
    end

    :ok
  end

  defp models_of(row), do: Ash.Query.filter(Model, provider_id == ^row.id)

  defp exists?(query, site_id), do: Ash.exists?(query, authorize?: false, tenant: site_id)

  defp test(actor, site_id, row) do
    case Providers.find(site_id, row.slug) do
      %{row: %ModelProvider{}} = provider -> match?({:ok, _row}, Providers.test(actor, provider))
      _gone -> false
    end
  end

  ## Refusals

  defp key_refused({:ok, _row} = ok, _field), do: ok

  defp key_refused({:error, %Ash.Error.Forbidden{} = error}, _field), do: {:error, error}

  defp key_refused({:error, error}, field) do
    refusals =
      for %{field: from, message: message} = each <- Map.get(error, :errors, []),
          is_binary(message),
          do: {field_of(from, field), sentence(message, each)}

    {:error, (refusals != [] && Enum.uniq_by(refusals, &elem(&1, 0))) || [{field, said()}]}
  end

  defp provider_refused({:ok, _row} = ok), do: ok
  defp provider_refused({:error, %Ash.Error.Forbidden{} = error}), do: {:error, error}
  defp provider_refused(error), do: key_refused(error, :address)

  defp field_of(:secret, field), do: field
  defp field_of(:name, _field), do: :name
  defp field_of(:base_url, _field), do: :address
  defp field_of(:embeds_url, _field), do: :embeds_url
  defp field_of(:session_header, _field), do: :session_header
  defp field_of(:headers, _field), do: :headers
  defp field_of(_other, field), do: field

  defp first_sentence(%{errors: [%{message: message} = error | _rest]}) when is_binary(message),
    do: sentence(message, error)

  defp first_sentence(_error), do: said()

  defp sentence(message, error),
    do: MishkaGervaz.Errors.translate_error(message, Map.get(error, :vars))

  defp said, do: gettext("This was not saved.")

  defp addressed?(%{needs: needs}), do: needs in [:address, :both]

  defp blank(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      kept -> kept
    end
  end

  defp blank(_value), do: nil
end
