defmodule Aikido.AI.Proxy.CredentialResolver do
  @moduledoc """
  Application boundary for resolving fresh authentication under the current scope.

  Called once per reservation inside the supervised attempt worker. Implementations
  own authorization, refresh serialization and storage. Returned keyword options
  are transient and must never be returned through the request signal pipeline.
  Use native authentication keys: `:api_key` or `:access_token`, `:auth_mode`,
  and optional `:chatgpt_account_id` for explicit OAuth account selection.
  Optional native `:req_http_options` diagnostic plugins and `:on_finch_request`
  callbacks may accompany authentication. They stay transient and compose with
  caller hooks; transport policy remains owned by the proxy. This lets applications
  use the proxy client directly while retaining their native request diagnostics.
  Original errors reach the caller through transient diagnostics; applications own redaction.
  """
  @callback resolve(reference :: map(), scope :: term(), controls :: keyword()) ::
              {:ok, keyword()} | {:error, term()}
end
