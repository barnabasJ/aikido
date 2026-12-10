defmodule Aikido.AI.Proxy.CredentialReference do
  @moduledoc "Persistable application credential reference; never resolved authentication."
  use Ash.TypedStruct

  typed_struct do
    field :resolver, :module do
      description "Module implementing the scoped credential resolver."
      allow_nil? false
    end

    field :reference, :map do
      description "Non-secret application identifier and resolver configuration."
      allow_nil? false
    end
  end
end
