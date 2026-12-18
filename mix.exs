defmodule Aikido.MixProject do
  use Mix.Project

  @version "0.1.0"

  def vsn do
    @version
  end

  def project do
    [
      app: :aikido,
      version: @version,
      elixir: "~> 1.20 and >= 1.20.5",
      elixirc_paths: elixirc_paths(Mix.env()),
      test_ignore_filters: ["test/fixtures/legacy_checkpoint/generate.exs"],
      consolidate_protocols: Mix.env() != :test,
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),

      # Docs
      name: "Aikido",
      description:
        "An autonomous agent framework for Elixir, built for workflows and multi-agent systems.",
      source_url: "https://github.com/barnabasJ/aikido",
      homepage_url: "https://github.com/barnabasJ/aikido",
      package: package(),
      docs: docs(),

      # Coverage
      test_coverage: [
        tool: ExCoveralls,
        summary: [threshold: 80],
        export: "cov",
        ignore_modules: [~r/^AikidoTest\./]
      ],

      # Dialyzer
      dialyzer: [
        plt_add_apps: [:mix]
      ],
      argus: [
        analyses: [:all],
        engine: :require,
        # Reviewed findings: independently addressed agent instances share this
        # callback module; DurableServer owns exit trapping; interface atoms are
        # generated from trusted Spark DSL. See the verification report.
        ignore: [
          findings: [
            {:blocking, {Aikido.AgentServer, :handle_call, 3}},
            {:shutdown, {Aikido.AgentServer, :terminate, 2}},
            {:unsafe_input,
             {Aikido.Domain.Extension.Transformers.Build, :public_action_interface, 2}}
          ]
        ]
      ]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :os_mon],
      mod: {Aikido.Application, []}
    ]
  end

  def cli do
    [
      preferred_envs: [
        bench: :dev,
        coveralls: :test,
        "coveralls.github": :test,
        "coveralls.lcov": :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test,
        "coveralls.cobertura": :test
      ]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp docs do
    [
      main: "readme",
      api_reference: false,
      source_ref: "v#{@version}",
      source_url: "https://github.com/barnabasJ/aikido",
      authors: ["barnabasJ", "Jido contributors"],
      groups_for_extras: [
        "Current Guides": [
          "guides/ash-integration.md",
          "guides/teams.md",
          "guides/runtime-patterns.md",
          "documentation/architecture/run-deadlines.md",
          "guides/ai-proxy.md",
          "guides/multi-tenancy.md"
        ],
        Examples: [
          "examples/agent_app/README.md",
          "examples/agent_app/AI.md"
        ],
        Project: ["CONTRIBUTING.md", "CHANGELOG.md", "LICENSE"]
      ],
      extras: [
        {"README.md", title: "Home"},
        {"guides/ash-integration.md", title: "Ash Integration"},
        {"guides/teams.md", title: "Teams"},
        {"guides/runtime-patterns.md", title: "Runtime Patterns"},
        {"documentation/architecture/run-deadlines.md", title: "Absolute AI Run Deadlines"},
        {"guides/ai-proxy.md", title: "Native Model Proxy"},
        {"guides/multi-tenancy.md", title: "Multi-Tenancy"},
        {"examples/agent_app/README.md", title: "Example Application", filename: "example-app"},
        {"examples/agent_app/AI.md", title: "AI Examples", filename: "ai-examples"},
        {"CONTRIBUTING.md", title: "Contributing"},
        {"CHANGELOG.md", title: "Changelog"},
        {"LICENSE", title: "Apache 2.0 License"}
      ],
      extra_section: "Guides",
      formatters: ["html"],
      skip_undefined_reference_warnings_on: ["CHANGELOG.md", "LICENSE"],
      groups_for_modules: [
        "Resource Extensions": [~r/^Aikido\.(?:Agent|Slice|Domain)\.Extension(?:\.|$)/],
        Durability: [~r/^Aikido\.Durable(?:\.|$)/],
        "Actions and Effects": [~r/^Aikido\.(?:Actions|Directives)(?:\.|$)/],
        Features: [
          ~r/^Aikido\.(?:Cron|FSM|AiReact|AiWorker|AI|Memory|Thread|Todo|Team)(?:\.|$)/
        ],
        Runtime: [Aikido, Aikido.Agent, Aikido.AgentServer, ~r/^Aikido\.AgentServer\./],
        "Types and DSL": [~r/^Aikido\.(?:Types|Dsl)(?:\.|$)/],
        Observability: [~r/^Aikido\.(?:Observe|Debug|Telemetry|Tracing)(?:\.|$)/]
      ]
    ]
  end

  defp package do
    [
      files: ["lib", "priv", "mix.exs", "README.md", "LICENSE", "NOTICE", "usage-rules.md"],
      maintainers: ["barnabasJ"],
      licenses: ["Apache-2.0"],
      links: %{
        "Documentation" => "https://github.com/barnabasJ/aikido/blob/main/README.md",
        "GitHub" => "https://github.com/barnabasJ/aikido",
        "Changelog" => "https://github.com/barnabasJ/aikido/blob/main/CHANGELOG.md"
      }
    ]
  end

  defp deps do
    [
      {:durable_server, "~> 0.1.6"},
      {:ekv, "~> 0.4", optional: true},
      # Aikido Deps
      {:ash, "~> 3.37 and >= 3.40.1"},
      {:ash_ai, "~> 1.3"},
      {:lua, "~> 1.0.2"},
      {:ash_lua,
       git: "https://github.com/barnabasJ/ash_lua.git",
       ref: "53fe11b883b7f8c8f6b85d07630bf78727a1efed"},
      {:simple_sat, "~> 0.1"},
      {:deep_merge, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:req_llm, "~> 1.29",
       git: "https://github.com/barnabasJ/req_llm.git",
       override: true,
       ref: "78ee402f5e3d4c86fdd16f5d1d5ee6c29e7c0848"},
      {:spark, "~> 2.2"},
      {:splode, "~> 0.3.0"},
      {:telemetry, "~> 1.3"},
      {:telemetry_metrics, "~> 1.1"},
      {:crontab, "~> 1.2"},
      {:time_zone_info, "~> 0.7"},
      {:phoenix_live_view, "~> 1.1 and >= 1.2.16", optional: true},
      {:makeup_json, "~> 1.0"},

      # Development & Test Dependencies
      {:ash_quint,
       git: "https://github.com/Torkan/ash_quint.git",
       ref: "fc45501f011621bb461b981cd3bdca427b3f7b07",
       only: [:dev, :test]},
      {:benchee, "~> 1.5", only: :dev, runtime: false},
      {:sourceror, "~> 1.12", only: [:dev, :test], runtime: false},
      {:git_ops, "~> 2.9", only: :dev, runtime: false},
      {:git_hooks, "~> 0.8", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test]},
      {:argus_beam, "~> 0.24.0", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:doctor, "~> 0.21", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:excoveralls, "~> 0.18.3", only: [:dev, :test]},
      {:expublish, "~> 2.7", only: [:dev], runtime: false},
      {:mix_test_watch, "~> 1.0", only: [:dev, :test], runtime: false},
      {:mimic, "~> 2.0", only: :test},
      {:lynx,
       git: "https://github.com/josevalim/lynx.git",
       ref: "40ca512f77070284248e88b3dbbaa26ee71f9535",
       only: :test},
      {:stream_data, "~> 1.4"},
      {:mix_test_interactive, "~> 5.1", only: :dev, runtime: false}
    ]
  end

  defp aliases do
    dsl_extensions =
      Enum.join(
        ~w(Aikido.Instance.Dsl Aikido.Agent.Extension Aikido.Slice.Extension
           Aikido.Team.Extension Aikido.AI.Extension Aikido.Domain.Extension
           Ash.TypedStruct.Dsl Aikido.Signal.Dsl),
        ","
      )

    [
      bench: ["run bench/run.exs"],

      # Helper to run docs
      docs: "docs -f html --open",

      # Regenerate current DSL references and formatter declarations
      "spark.formatter": "spark.formatter --extensions #{dsl_extensions}",
      "spark.docs": [
        "spark.cheat_sheets --extensions #{dsl_extensions}",
        "spark.formatter"
      ],

      # Run to check the quality of your code
      q: ["quality"],
      quality: [
        "compile --warnings-as-errors",
        "format --check-formatted",
        "credo --min-priority high",
        "argus --all --fail-above 0",
        "dialyzer"
      ]
    ]
  end
end
