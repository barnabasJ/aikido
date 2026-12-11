module
public import Elixir.Aikido.AI.Proxy.Affinity
@[expose] public section
namespace AikidoProxyAdoptionProof
open Lynx
open Elixir.Aikido.AI.Proxy

/-- Every weighted native model state adopts the successful normalized binding,
independently of previous affinity and all unrelated state/configuration fields. -/
theorem adoption_replaces_only_the_affinity (entries : List (Term × Term)) (model policy binding : Term)
    (state_model : Term.getMapKeys [.atom "model"] (.map entries) = [model])
    (model_shape : Term.getMapKeys [.atom "__struct__", .atom "policy"] model = [.atom "Elixir.Aikido.AI.Proxy.Config", policy])
    (weighted : Term.getMapKeys [.atom "routing"] policy = [.atom "weighted_sticky"])
    (binding_shape : Term.getMapKeys [.atom "__struct__"] binding = [.atom "Elixir.Aikido.AI.Proxy.Affinity"]) :
    Affinity.«adopt_binding/2» (.map entries) binding =
      .ok (.map (Term.mapPut (.atom "proxy_affinity") binding entries)) := by
  simp [Affinity.«adopt_binding/2», state_model, model_shape, weighted, binding_shape, Erlang.maps.«put/3»]
end AikidoProxyAdoptionProof
