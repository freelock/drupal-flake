{
  description = "Template for Drupal development environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-php81.url =
      "github:NixOS/nixpkgs/f4b140d5b253f5e2a1ff4e5506edbf8267724bde";
    nixpkgs-php74.url =
      "github:NixOS/nixpkgs/6e3a86f2f73a466656a401302d3ece26fba401d9";
    flake-parts.url = "github:hercules-ci/flake-parts";
    systems.url = "github:nix-systems/default";
    process-compose-flake.url = "github:Platonic-Systems/process-compose-flake";
    services-flake.url = "github:juspay/services-flake";
  };

  outputs = inputs@{ self, nixpkgs, nixpkgs-php81, nixpkgs-php74, flake-parts, systems
    , process-compose-flake, services-flake, ... }:
    let
      templateFlake = import ./template/flake.nix;
      templateOutputs = templateFlake.outputs inputs;

    in {
      formatter = nixpkgs.lib.genAttrs (import systems)
        (system: let pkgs = import nixpkgs { inherit system; }; in pkgs.nixfmt);

      templates.default = {
        path = ./template;
        description = "Development environment for Drupal with Nix";
        welcomeText = ''
          # Drupal Development Environment

          Your new Drupal environment has been created!

          ## Quick Start:

          1. For a new directory, initialize Git and stage the Nix files. Keep runtime files out of Git (see below).
          2. Run `nix develop` to enter the dev shell, or `direnv allow` to load it automatically.
          3. Run `setup-drupal` to choose a Drupal package, PHP version and port.
          4. Reload direnv or exit and re-enter `nix develop` to apply the new settings.
          5. Run `start-detached`, then open the site URL to finish the Drupal installer.
          6. Run `?` for all commands, including `start-demo` for a one-shot demo.

          ```
          git init
          printf '\n/.direnv/\n/data/\n' >> .gitignore
          git add .gitignore .envrc flake.nix flake.lock .services
          ```

          ## Key Commands:
          - `start-detached` - Start development environment in background
          - `pc-status` - Check if services are running
          - `pc-attach` - Connect to running services TUI
          - `pc-stop` - Stop services for this project
          - `setup-starship-prompt` - Add status indicator to your shell prompt

          ## Development Workflow:
          1. `start-detached` - Start services in background
          2. `pc-status` - Verify everything is running
          3. Code away! The starship prompt shows when services are active.
          4. `pc-stop` - Stop when done

          Run `?` in the devShell for complete command reference.
        '';
      };

      # Re-export the template's outputs to maintain direct usability
      inherit (templateOutputs) packages apps devShells;
    };
}
