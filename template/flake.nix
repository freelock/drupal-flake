{
  description = "PHP flake for Drupal development";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-php74.url =
      "github:NixOS/nixpkgs/6e3a86f2f73a466656a401302d3ece26fba401d9";
    flake-parts.url = "github:hercules-ci/flake-parts";
    systems.url = "github:nix-systems/default";
    process-compose-flake.url = "github:Platonic-Systems/process-compose-flake";
    services-flake.url = "github:juspay/services-flake";
  };

  outputs = inputs:

    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = import inputs.systems;
      imports = [ inputs.process-compose-flake.flakeModule ];

      perSystem = { self', pkgs, config, lib, system, ... }:
        let
          # Add nixpkgs-php74 for PHP 7.4 support
          pkgs-php74 = import inputs.nixpkgs-php74 { inherit system; };

          inherit (builtins) match;

          # Load local extensions if available
          localExtensions =
            if builtins.pathExists ./nix/local-extensions.nix then
              import ./nix/local-extensions.nix { inherit pkgs lib system; }
            else {
              extraPhpExtensions = [ ];
              extraNixPackages = [ ];
              customTools = [ ];
              extraPaths = [ ];
              extraPhpConfig = "";
              extraShellHook = "";
            };

          # Function to read env vars with defaults
          getEnvWithDefault = name: default:
            let
              envValue = builtins.getEnv name;
              envFileStr = builtins.readFile (toString ./.env);
              envFile = builtins.tryEval (if builtins.pathExists ./.env then
                builtins.listToAttrs (builtins.map (line:
                  let pair = match "([^=]+)=(.*)" line;
                  in if pair == null then
                    null
                  else {
                    name = builtins.head pair;
                    value = builtins.elemAt pair 1;
                  }) (builtins.filter
                    (line: line != "" && !(lib.hasPrefix "#" line))
                    (lib.splitString "\n" envFileStr)))
              else
                { });
              envVars = if envFile.success then envFile.value else { };
            in if envValue != "" then
              envValue
            else if builtins.hasAttr name envVars then
              envVars.${name}
            else
              default;

          # Configuration with environment fallbacks
          projectName = getEnvWithDefault "PROJECT_NAME" "drupal-demo";
          domain = getEnvWithDefault "DOMAIN" "${projectName}.ddev.site";
          port = getEnvWithDefault "PORT" "8088";
          phpVersion = getEnvWithDefault "PHP_VERSION" "php85";
          # Get the appropriate package set based on PHP version
          drupalPackage = getEnvWithDefault "DRUPAL_PACKAGE" "drupal/cms";
          phpTimeout = lib.strings.toInt (getEnvWithDefault "PHP_TIMEOUT" "60");
          maxRam = getEnvWithDefault "MAX_RAM" "512M";
          docroot = getEnvWithDefault "DOCROOT" "web";
          servicesDisabledValue =
            getEnvWithDefault "DRUPAL_FLAKE_SERVICES_DISABLED" "0";
          servicesDisabled = builtins.elem
            (lib.toLower servicesDisabledValue) [ "1" "true" "yes" "on" ];
          # Calculate the relative path from docroot to project root
          projectRoot = if docroot == "." then
            "."
          else if builtins.match "^[^/]+$" docroot != null then
            "../"
          else
            "../" + builtins.concatStringsSep "" (builtins.genList (i: "../")
              ((builtins.length
                (builtins.filter (x: x != "") (lib.splitString "/" docroot)))
                - 1));
          # Use relative path, but php-fpm.nix should handle the absolute path conversion
          dbSocket =
            getEnvWithDefault "DB_SOCKET" "data/${projectName}-db/mysql.sock";

          inherit (inputs.services-flake.lib) multiService;

          # Create a final combined pkgs that includes both package sets
          # This allows us to use either the standard nixpkgs or the php74 version
          finalPkgs = pkgs // {
            php74 = pkgs-php74.php74;
          } // (lib.optionalAttrs (pkgs-php74 ? drush) {
            drush = pkgs-php74.drush;
          });

          baseConfig = {
            imports = [
              inputs.services-flake.processComposeModules.default
              # (multiService ./.services/caddy.nix)
              (multiService ./.services/php-fpm.nix)
              (multiService ./.services/init.nix)
              (multiService ./.services/config.nix)
              (multiService ./.services/nix-settings.nix)
            ];

            services.mysql."${projectName}-db" = {
              enable = true;
              settings.mysqld = lib.recursiveUpdate {
                # Optional: Set other MySQL settings
                # port = 3307;
                # bind_address = "127.0.0.1";
                skip_grant_tables = true;
                skip_networking = true;
                transaction_isolation = "READ-COMMITTED";
              } (lib.optionalAttrs
                (getEnvWithDefault "MYSQL_INNODB_BUFFER_POOL_SIZE" "" != "") {
                  # CI/Environment-specific MySQL resource constraints
                  innodb_buffer_pool_size =
                    getEnvWithDefault "MYSQL_INNODB_BUFFER_POOL_SIZE" "128M";
                  innodb_log_file_size =
                    getEnvWithDefault "MYSQL_INNODB_LOG_FILE_SIZE" "32M";
                  innodb_log_buffer_size =
                    getEnvWithDefault "MYSQL_INNODB_LOG_BUFFER_SIZE" "8M";
                  key_buffer_size =
                    getEnvWithDefault "MYSQL_KEY_BUFFER_SIZE" "32M";
                  max_connections = lib.strings.toInt
                    (getEnvWithDefault "MYSQL_MAX_CONNECTIONS" "50");
                  table_open_cache = lib.strings.toInt
                    (getEnvWithDefault "MYSQL_TABLE_OPEN_CACHE" "128");
                  sort_buffer_size =
                    getEnvWithDefault "MYSQL_SORT_BUFFER_SIZE" "1M";
                  read_buffer_size =
                    getEnvWithDefault "MYSQL_READ_BUFFER_SIZE" "512K";
                  read_rnd_buffer_size =
                    getEnvWithDefault "MYSQL_READ_RND_BUFFER_SIZE" "1M";
                  query_cache_size =
                    getEnvWithDefault "MYSQL_QUERY_CACHE_SIZE" "32M";
                  thread_stack = getEnvWithDefault "MYSQL_THREAD_STACK" "256K";
                  tmp_table_size =
                    getEnvWithDefault "MYSQL_TMP_TABLE_SIZE" "32M";
                  max_heap_table_size =
                    getEnvWithDefault "MYSQL_MAX_HEAP_TABLE_SIZE" "32M";
                });
              initialDatabases = [{
                name = "drupal"; # Database name
              }];

            };
            services.php-fpm."${projectName}-php" = {
              enable = true;
              # Override PHP version:
              phpVersion = phpVersion;
              # Pass the appropriate package set based on PHP version
              pkgs = finalPkgs;
              # TODO: This currently should have ${PWD}/ prefixing it, so this is currently wrong.
              dbSocket = dbSocket;
              # Pass extra PHP extensions from local extensions
              extraPhpExtensions = localExtensions.extraPhpExtensions or [ ];
              # Pass extra paths from local extensions
              extraPaths = localExtensions.extraPaths or [ ];
              # Pass extra PHP configuration from local extensions
              extraPhpConfig = localExtensions.extraPhpConfig or "";
              # Set PHP timeout and memory limit
              phpTimeout = phpTimeout;
              maxRam = maxRam;
            };
            services.nginx."${projectName}-nginx" = {
              enable = true;

              # Without this Nginx always claims port 8080, and can't be started elsewhere.
              port = lib.strings.toInt port;
              # Override domain:
              httpConfig = ''
                                server {
                                  listen ${port};
                                  server_name ${domain} localhost 127.0.0.1;
                                  root ${docroot};
                                  index index.php index.html index.htm;

                                  # Allow large file uploads (must match PHP settings)
                                  client_max_body_size 100M;

                                  # logging
                                  access_log data/${projectName}-nginx/${projectName}-access.log;
                                  error_log data/${projectName}-nginx/${projectName}-error.log;

                                  location / {
                                    try_files $uri $uri/ /index.php?$query_string;
                                  }

                                  location ~ \.php$ {
                                    fastcgi_split_path_info ^(.+\.php)(/.+)$;
                                    fastcgi_pass unix:/tmp/${projectName}-php.sock;
                                    fastcgi_index index.php;
                                    include ${pkgs.nginx}/conf/fastcgi_params;

                                    fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
                                    fastcgi_param PATH_INFO $fastcgi_path_info;
                                    fastcgi_param QUERY_STRING $query_string;
                                    fastcgi_intercept_errors on;
                		                # Set read timeout based on PHP timeout + buffer
                                    fastcgi_read_timeout ${
                                      toString (phpTimeout + 30)
                                    };
                		                # Drupal sends big headers in dev mode, need to increase buffer size
                                    fastcgi_buffer_size 128k;
                                    fastcgi_buffers 4 256k;
                                    fastcgi_busy_buffers_size 256k;
                                  }

                                  # Deny access to . files
                                  location ~ /\. {
                                    deny all;
                                  }

                                  # Allow fpm ping and status
                                  location ~ ^/(fpm-status|fpm-ping)$ {
                                    access_log off;
                                    allow 127.0.0.1;
                                    deny all;
                                    fastcgi_pass unix:data/php/php-fpm.sock;
                                    include ${pkgs.nginx}/conf/fastcgi_params;
                                  }

                                }
              '';
            };

            #services.caddy."${projectName}" = {
            #  enable = true;
            # Override domain:
            #  settings.domain = domain;
            #};
            services.nix-settings."nix-settings" = {
              enable = true;
              # Set the project name
              projectName = projectName;
              # Set the domain
              domain = domain;
              # Set the port
              port = port;
              # Set the docroot
              docroot = docroot;
              # Set the project root relative path
              projectRoot = projectRoot;
              # Set the MySQL socket path
              dbSocket = dbSocket;
            };

          } // lib.optionalAttrs (!servicesDisabled
            && builtins.getEnv "CI" == ""
            && builtins.getEnv "GITLAB_CI" == ""
            && builtins.getEnv "GITHUB_ACTIONS" == "") {
              # Open browser to the domain (only if not in CI environment)
              settings.processes.open-browser = {
                command = ''
                  sleep 2
                  xdg-open http://${domain}:${port}
                '';
                depends_on."${projectName}-nginx".condition = "process_healthy";
              };
            };

        in {
          process-compose."default" = { ... }:
            baseConfig // {
              # Override process-compose CLI options
              cli.options = {
                # Enable REST server on port 8080 instead of disabling it
                no-server = false;
                # Use Unix domain socket (path set via PC_SOCKET_PATH env var)
                use-uds = true;
              };

              # Create status file when process-compose starts
              settings.processes.pc-status-start = {
                command =
                  "echo '${projectName}' > /tmp/pc-running-${projectName}";
                availability.restart = "no";
              };
            };

          # Detached target - same as default but runs in background
          process-compose."detached" = { ... }:
            baseConfig // {
              # Override process-compose CLI options
              cli.options = {
                # Enable REST server on port 8080 instead of disabling it
                no-server = false;
                # Use Unix domain socket (path set via PC_SOCKET_PATH env var)
                use-uds = true;
              };
            };

          # Demo package that wraps process-compose demo with argument parsing
          packages.demo = pkgs.writeScriptBin "demo" ''
            #!${pkgs.bash}/bin/bash

            case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
              1|true|TRUE|yes|YES|on|ON)
                echo "Error: drupal-flake service startup is disabled in this environment."
                exit 1
                ;;
            esac

            # Default values
            DRUPAL_PACKAGE="drupal/cms"
            PROJECT_NAME=""
            COMPOSER_OPTIONS=""
            DETACHED_MODE=false

            # Parse flags first
            while [ $# -gt 0 ]; do
              case "$1" in
                --help|-h)
                  echo "Usage: nix run .#demo [-- [--detached|--no-tui] [DRUPAL_PACKAGE] [PROJECT_NAME] [COMPOSER_OPTIONS]]"
                  echo ""
                  echo "Flags:"
                  echo "  --detached, --no-tui  Run without TUI (for CI/testing)"
                  echo ""
                  echo "Arguments:"
                  echo "  DRUPAL_PACKAGE   Drupal package to install (default: drupal/cms)"
                  echo "                   Examples: drupal/cms, drupal/recommended-project, phenaproxima/xb-demo"
                  echo "  PROJECT_NAME     Custom project name (default: drupal-demo)"
                  echo "                   If provided, creates .env file with this name"
                  echo "  COMPOSER_OPTIONS Additional composer create-project options"
                  echo "                   Example: --stability=dev"
                  echo ""
                  echo "Examples:"
                  echo "  nix run .#demo                                            # Use defaults"
                  echo "  nix run .#demo -- --detached                             # Run without TUI"
                  echo "  nix run .#demo -- phenaproxima/xb-demo                   # Install XB demo"
                  echo "  nix run .#demo -- phenaproxima/xb-demo my-project        # With custom name"
                  echo "  nix run .#demo -- --detached phenaproxima/xb-demo my-project --stability=dev"
                  exit 0
                  ;;
                --detached|--no-tui)
                  DETACHED_MODE=true
                  shift
                  ;;
                *)
                  break
                  ;;
              esac
            done

            # Parse positional arguments
            if [ -n "''${1:-}" ]; then
              DRUPAL_PACKAGE="$1"
            fi
            if [ -n "''${2:-}" ]; then
              PROJECT_NAME="$2"
            fi
            # Handle composer options (may have multiple arguments)
            if [ $# -gt 2 ]; then
              shift 2
              COMPOSER_OPTIONS="$*"
            fi

            # Determine effective project name
            EFFECTIVE_PROJECT_NAME="''${PROJECT_NAME:-${projectName}}"

            echo "Starting demo with:"
            echo "  Package: $DRUPAL_PACKAGE"  
            echo "  Project Name: $EFFECTIVE_PROJECT_NAME"
            echo "  Composer Options: ''${COMPOSER_OPTIONS:-none}"
            echo ""

            # Create .env file if custom project name is provided  
            if [ -n "$PROJECT_NAME" ] && [ ! -f ".env" ]; then
              echo "Creating .env file with custom project name: $PROJECT_NAME"
              if [ -f ".env.example" ]; then
                cp .env.example .env
                ${pkgs.gnused}/bin/sed -i "s/^# PROJECT_NAME=.*/PROJECT_NAME=$PROJECT_NAME/" .env
              else
                # For remote flakes, create a basic .env file
                echo "PROJECT_NAME=$PROJECT_NAME" > .env
                echo "DOMAIN=$EFFECTIVE_PROJECT_NAME.ddev.site" >> .env  
                echo "PORT=${port}" >> .env
                echo "DOCROOT=web" >> .env
              fi
            fi

            # Override environment variables for this run
            export PROJECT_NAME="$EFFECTIVE_PROJECT_NAME"
            export DOMAIN="$EFFECTIVE_PROJECT_NAME.ddev.site"
            export DOCROOT="web"
            export DEMO_DRUPAL_PACKAGE="$DRUPAL_PACKAGE"
            export DEMO_COMPOSER_OPTIONS="$COMPOSER_OPTIONS"

            # Set detached mode environment variable for demo-static to use
            if [ "$DETACHED_MODE" = "true" ]; then
              echo "Starting in detached/no-TUI mode..."
              export DEMO_DETACHED_MODE=true
            fi

            # Run the demo-static directly - it will use the exported variables
            ${self'.packages.demo-static}/bin/demo-static
          '';

          # Wrapper for demo-static that can handle detached mode
          packages.demo-static = pkgs.writeScriptBin "demo-static" ''
            #!${pkgs.bash}/bin/bash

            case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
              1|true|TRUE|yes|YES|on|ON)
                echo "Error: drupal-flake service startup is disabled in this environment."
                exit 1
                ;;
            esac

            # Get the actual demo-static-internal binary
            DEMO_STATIC_BIN="${self'.packages.demo-static-internal}/bin/demo-static-internal"

            # If DEMO_DETACHED_MODE is set, run in background with --tui=false
            if [ "''${DEMO_DETACHED_MODE:-}" = "true" ]; then
              echo "Starting demo in detached mode..."
              
              # Create a modified version that adds --tui=false, then run detached
              TEMP_WRAPPER=$(mktemp)
              trap "rm -f $TEMP_WRAPPER" EXIT
              
              # Copy the original script and add --tui=false
              ${pkgs.gnused}/bin/sed 's/process-compose --use-uds/process-compose --tui=false --use-uds/g' "$DEMO_STATIC_BIN" > "$TEMP_WRAPPER"
              chmod +x "$TEMP_WRAPPER"
              
              # Run the modified script in background using setsid to properly detach
              mkdir -p ./data
              setsid "$TEMP_WRAPPER" "$@" </dev/null >./data/demo-detached.log 2>&1 &
              PC_PID=$!
              
              sleep 3  # Give it time to start
              
              # Check if process is still running
              if kill -0 $PC_PID 2>/dev/null; then
                echo "✅ Demo started in background (PID: $PC_PID)"
                echo "   Check logs: ./data/demo-detached.log"
                echo "   Use 'kill $PC_PID' to stop"
              else
                echo "❌ Failed to start demo in background"
                echo "   Check logs: ./data/demo-detached.log"
                exit 1
              fi
            else
              # Run the original script
              exec "$DEMO_STATIC_BIN" "$@"
            fi
          '';

          # Static demo process-compose (the original functionality) 
          process-compose."demo-static-internal" = { ... }:
            lib.recursiveUpdate baseConfig {
              # Override process-compose CLI options
              cli.options = {
                # Enable REST server on port 8080 instead of disabling it
                no-server = false;
                # Use Unix domain socket (path set via PC_SOCKET_PATH env var)
                use-uds = true;
              };
              services.init."cms" = {
                enable = true;
                projectName = projectName;
                drupalPackage = drupalPackage;
                recipe = "\${DEMO_RECIPE:-}";
                composerOptions = "";
                customProjectName = "";
                dbSocket = dbSocket;
                maxRam = maxRam;
              };
              settings.processes.cms = {
                # The installer needs the socket and the initial Drupal database.
                depends_on."${projectName}-db-configure".condition =
                  "process_completed_successfully";
                readiness_probe = {
                  # Check if Drupal is installed
                  exec.command = "test -f web/index.php";
                  initial_delay_seconds = 1;
                  period_seconds = 3;
                  timeout_seconds = 1;
                  success_threshold = 1;
                  failure_threshold = 60;
                };
                availability = { restart = "no"; };
              };

              # Make other services depend on the Drupal installation
              settings.processes."nix-settings".depends_on.cms.condition =
                "process_completed_successfully";
              settings.processes."${projectName}-php".depends_on.cms.condition =
                "process_completed_successfully";
              settings.processes."${projectName}-nginx".depends_on.cms.condition =
                "process_completed_successfully";
            };

          # Config target to install drupal from config
          process-compose."config" = { ... }:
            lib.recursiveUpdate baseConfig {
              # Override process-compose CLI options
              cli.options = {
                # Enable REST server on port 8080 instead of disabling it
                no-server = false;
                # Use Unix domain socket (path set via PC_SOCKET_PATH env var)
                use-uds = true;
              };
              services.config."cms" = {
                enable = true;
                projectName = projectName;
                maxRam = maxRam;
              };
              settings.processes.cms = {
                depends_on = {
                  "nix-settings" = {
                    condition = "process_completed_successfully";
                  };
                };
                availability = { restart = "no"; };
              };

              # Make other services depend on the Drupal installation
              #settings.processes."nix-settings".depends_on.cms.condition = "process_completed_successfully";
              settings.processes."${projectName}-php".depends_on.cms.condition =
                "process_completed_successfully";
              settings.processes."${projectName}-nginx".depends_on.cms.condition =
                "process_completed_successfully";
            };

          # Guard the public process-compose apps as well as the dev-shell
          # shortcuts. The generated packages remain available internally so the
          # wrappers can execute them after checking the host policy.
          packages.start-guarded = pkgs.writeScriptBin "start-guarded" ''
            #!${pkgs.bash}/bin/bash
            case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
              1|true|TRUE|yes|YES|on|ON)
                echo "Error: drupal-flake service startup is disabled in this environment."
                exit 1
                ;;
            esac
            exec ${config.packages.default}/bin/default "$@"
          '';
          packages.detached-guarded = pkgs.writeScriptBin "detached-guarded" ''
            #!${pkgs.bash}/bin/bash
            case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
              1|true|TRUE|yes|YES|on|ON)
                echo "Error: drupal-flake service startup is disabled in this environment."
                exit 1
                ;;
            esac
            exec ${config.packages.detached}/bin/detached "$@"
          '';
          packages.config-guarded = pkgs.writeScriptBin "config-guarded" ''
            #!${pkgs.bash}/bin/bash
            case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
              1|true|TRUE|yes|YES|on|ON)
                echo "Error: drupal-flake service startup is disabled in this environment."
                exit 1
                ;;
            esac
            exec ${config.packages.config}/bin/config "$@"
          '';
          apps.default = {
            type = "app";
            program = "${self'.packages.start-guarded}/bin/start-guarded";
            meta.description = "Start the Drupal development environment unless host policy disables services";
          };
          apps.detached = {
            type = "app";
            program = "${self'.packages.detached-guarded}/bin/detached-guarded";
            meta.description = "Start the Drupal development environment detached unless disabled";
          };
          apps.config = {
            type = "app";
            program = "${self'.packages.config-guarded}/bin/config-guarded";
            meta.description = "Install Drupal from config unless host policy disables services";
          };

          # Minimal, pinned tools for CI; fixture tests do not need the PHP stack.
          devShells.ci = pkgs.mkShellNoCC {
            packages = with pkgs; [
              bash coreutils curl findutils gawk git gnugrep gnused jq
              procps shadow util-linux
            ];
          };

          # Dev shell for debugging
          devShells.default = let
            # Prepare local extension packages safely
            localPackages = (localExtensions.extraNixPackages or [ ])
              ++ (localExtensions.customTools or [ ]);
          in pkgs.mkShellNoCC {
            inputsFrom =
              [ config.process-compose."default".services.outputs.devShell ];
            # Adds a "demo" command to start the demo scripts
            nativeBuildInputs = [
              self'.packages.demo
              (pkgs.writeScriptBin "drupal-download"
                (builtins.readFile ./.services/lib/common.sh + builtins.readFile ./.services/bin/drupal-download))
              (pkgs.writeScriptBin "setup-drupal"
                (builtins.readFile ./.services/lib/common.sh + builtins.readFile ./.services/bin/setup-drupal))
              (pkgs.writeScriptBin "setup-settings"
                (builtins.readFile ./.services/bin/setup-settings))
              (pkgs.writeScriptBin "drupal-recipe"
                (builtins.readFile ./.services/bin/drupal-recipe))
              (pkgs.writeScriptBin "drupal-install"
                (builtins.readFile ./.services/bin/drupal-install))
              (pkgs.writeScriptBin "start-config" ''
                #!${pkgs.bash}/bin/bash
                case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
                  1|true|TRUE|yes|YES|on|ON)
                    echo "Error: drupal-flake service startup is disabled in this environment."
                    exit 1
                    ;;
                esac
                nix run .#config
              '')
              (pkgs.writeScriptBin "start-demo" ''
                #!${pkgs.bash}/bin/bash

                case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
                  1|true|TRUE|yes|YES|on|ON)
                    echo "Error: drupal-flake service startup is disabled in this environment."
                    exit 1
                    ;;
                esac

                # Default values
                DETACHED_MODE=false

                # Parse flags first
                while [ $# -gt 0 ]; do
                  case "$1" in
                    --help|-h)
                      echo "Usage: start-demo [--detached|--no-tui] [DRUPAL_PACKAGE] [PROJECT_NAME] [COMPOSER_OPTIONS]"
                      echo ""
                      echo "Flags:"
                      echo "  --detached, --no-tui  Run without TUI (for CI/testing)"
                      echo ""
                      echo "Arguments:"
                      echo "  DRUPAL_PACKAGE   Drupal package to install (default: drupal/cms)"
                      echo "                   Examples: drupal/cms, drupal/recommended-project, phenaproxima/xb-demo"
                      echo "  PROJECT_NAME     Custom project name (default: drupal-demo)"
                      echo "                   If provided, creates .env file with this name"
                      echo "  COMPOSER_OPTIONS Additional composer create-project options"
                      echo "                   Example: --stability=dev"
                      echo ""
                      echo "Examples:"
                      echo "  start-demo                                    # Use defaults (interactive)"
                      echo "  start-demo --detached                         # Run without TUI"
                      echo "  start-demo phenaproxima/xb-demo              # Install XB demo"
                      echo "  start-demo --detached phenaproxima/xb-demo my-project"
                      echo "  start-demo --detached drupal/cms my-project --stability=dev"
                      echo ""
                      echo "Equivalent nix run commands:"
                      echo "  nix run .#demo                                # Use defaults"
                      echo "  nix run .#demo -- --detached                  # Run without TUI"
                      exit 0
                      ;;
                    --detached|--no-tui)
                      DETACHED_MODE=true
                      shift
                      ;;
                    *)
                      break
                      ;;
                  esac
                done

                # Build the command
                if [ "$DETACHED_MODE" = "true" ]; then
                  echo "Starting demo in detached mode..."
                  nix run .#demo -- --detached "$@"
                else
                  nix run .#demo -- "$@"
                fi
              '')
              (pkgs.writeScriptBin "start" ''
                #!${pkgs.bash}/bin/bash
                case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
                  1|true|TRUE|yes|YES|on|ON)
                    echo "Error: drupal-flake service startup is disabled in this environment."
                    exit 1
                    ;;
                esac
                exec ${self'.packages.start-guarded}/bin/start-guarded "$@"
              '')
              (pkgs.writeScriptBin "start-detached" ''
                #!${pkgs.bash}/bin/bash
                case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}" in
                  1|true|TRUE|yes|YES|on|ON)
                    echo "Error: drupal-flake service startup is disabled in this environment."
                    exit 1
                    ;;
                esac
                echo "🚀 Starting ${projectName} development environment in detached mode..."

                # Use setsid to properly detach the process while keeping server functionality
                mkdir -p ./data

                # In CI environments, ensure socket directory exists and log more info
                if [ -n "''${CI:-}" ] || [ -n "''${GITLAB_CI:-}" ] || [ -n "''${GITHUB_ACTIONS:-}" ]; then
                  echo "   Running in CI mode with reduced resource usage"
                  # Ensure socket directory exists
                  mkdir -p /tmp
                  # Ensure socket path is set for CI
                  export PC_SOCKET_PATH="/tmp/process-compose-${projectName}.sock"
                  export PROCESS_COMPOSE_SOCKET="$PC_SOCKET_PATH"
                fi
                export PC_DISABLE_TUI=1

                # Use the same evaluated configuration as the dev shell (and
                # its socket and URL), without snapshotting runtime files again.
                setsid ${self'.packages.start-guarded}/bin/start-guarded </dev/null >./data/process-compose.log 2>&1 &
                COMPOSE_PID=$!
                sleep 5

                # Check if process is still running
                if kill -0 $COMPOSE_PID 2>/dev/null; then
                  echo "✅ Development environment started in background (PID: $COMPOSE_PID)"
                  echo "   Use 'pc-stop' to stop the services"
                  echo "   View process logs: tail -f ./data/process-compose.log"
                  echo "   Check status: pc-status"
                  echo "   Site URL: http://${domain}:${port}"
                  echo "   Process logs: ./data/process-compose.log"
                  echo "   Nginx logs: ./data/${projectName}-nginx/"
                else
                  echo "❌ Failed to start development environment"
                  echo "   Check process logs: ./data/process-compose.log"
                  exit 1
                fi
              '')
              (pkgs.writeScriptBin "pc-stop" ''
                #!${pkgs.bash}/bin/bash
                echo "🛑 Stopping ${projectName} development environment..."

                # Use the socket to stop this specific project
                if [ -n "''${PC_SOCKET_PATH:-}" ] && [ -e "''${PC_SOCKET_PATH}" ]; then
                  echo "   Stopping via socket: ''${PC_SOCKET_PATH}"
                  process-compose down || true
                  echo "✅ ${projectName} development environment stopped"
                else
                  echo "ℹ️  ${projectName} development environment is not running"
                fi
              '')
              # Legacy alias for backward compatibility
              (pkgs.writeScriptBin "stop-detached" ''
                #!${pkgs.bash}/bin/bash
                echo "⚠️  'stop-detached' is deprecated, use 'pc-stop' instead"
                pc-stop "$@"
              '')
              (pkgs.writeScriptBin "stop-all" ''
                #!${pkgs.bash}/bin/bash
                echo "🛑 Stopping ALL process-compose development environments..."

                # Find all process-compose processes and stop them
                if pgrep -f "process-compose" >/dev/null 2>&1; then
                  echo "   Found running process-compose instances, stopping them..."
                  pkill -f "process-compose" || true
                  sleep 2

                  # Clean up any remaining processes
                  pkill -f "process-compose" -9 || true

                  # Clean up status files
                  rm -f /tmp/pc-running-* 2>/dev/null || true

                  echo "✅ All development environments stopped"
                else
                  echo "ℹ️  No process-compose instances found"
                fi
              '')
            ];
            buildInputs = (with pkgs; [
              # Add process-compose for attach command
              process-compose
              (writeScriptBin "nix-settings"
                (builtins.readFile ./.services/bin/nix-settings))
              (writeScriptBin "refresh-flake"
                (builtins.readFile ./.services/bin/refresh-flake))
              (writeScriptBin "setup-starship-prompt"
                (builtins.readFile ./.services/bin/setup-starship-prompt))
              (writeScriptBin "phpunit-setup"
                (builtins.readFile ./.services/bin/phpunit-setup))
              (writeScriptBin "phpunit-module"
                (builtins.readFile ./.services/bin/phpunit-module))
              (writeScriptBin "phpunit-custom"
                (builtins.readFile ./.services/bin/phpunit-custom))
              (writeScriptBin "playwright-setup"
                (builtins.readFile ./.services/bin/playwright-setup))
              (writeScriptBin "xdrush" ''
                #!${pkgs.bash}/bin/bash
                # Create logs directory if it doesn't exist
                mkdir -p "$PROJECT_ROOT/data/logs"
                mkdir -p "$PROJECT_ROOT/data/xdebug_profiles"

                if [ "${phpVersion}" = "php74" ] && command -v drush >/dev/null 2>&1; then
                  # Use standalone drush with PHP 7.4
                  DRUSH_BIN="drush"
                elif [ -x "$PROJECT_ROOT/vendor/bin/drush" ]; then
                  # Support Composer's standard binary directory.
                  DRUSH_BIN="$PROJECT_ROOT/vendor/bin/drush"
                elif [ -x "$PROJECT_ROOT/bin/drush" ]; then
                  # Support the alternative binary directory used by kickstart.
                  DRUSH_BIN="$PROJECT_ROOT/bin/drush"
                else
                  echo "Error: Could not find an executable drush binary in vendor/bin or bin/"
                  exit 1
                fi

                XDEBUG_MODE=debug \
                  XDEBUG_CONFIG="client_host=localhost client_port=9003" \
                  XDEBUG_TRIGGER=1 \
                  "$DRUSH_BIN" "$@"
              '')
              (writeScriptBin "xphpunit" ''
                #!${pkgs.bash}/bin/bash
                # PHPUnit wrapper with Xdebug debugging enabled
                # Create logs directory if it doesn't exist  
                mkdir -p "$PROJECT_ROOT/data/logs"
                mkdir -p "$PROJECT_ROOT/data/xdebug_profiles"

                # Run PHPUnit with Xdebug debugging enabled
                php -d xdebug.mode=debug \
                  -d xdebug.start_with_request=yes \
                  -d xdebug.client_host=localhost \
                  -d xdebug.client_port=9003 \
                  "$PROJECT_ROOT/vendor/bin/phpunit" "$@"
              '')
              (writeScriptBin "xdebug-profile-on" ''
                #!${pkgs.bash}/bin/bash
                echo "⚠️  XDebug profiling requires manual configuration."
                echo "   To enable profiling, you can:"
                echo "   1. Add ?XDEBUG_PROFILE=1 to your URL for individual requests"
                echo "   2. Set cookie XDEBUG_PROFILE=1 in your browser"
                echo "   3. Use environment variable: export XDEBUG_MODE=debug,profile"
                echo ""
                echo "   Profiles will be saved to: data/xdebug_profiles/"
                echo "   Current xdebug.mode: debug (for debugging)"
              '')
              (writeScriptBin "xdebug-profile-off" ''
                #!${pkgs.bash}/bin/bash
                echo "ℹ️  XDebug profiling is controlled per-request."
                echo "   Remove ?XDEBUG_PROFILE=1 from URLs or XDEBUG_PROFILE cookie to disable."
              '')
              (writeScriptBin "pc-status" ''
                #!${pkgs.bash}/bin/bash
                SOCKET="''${PC_SOCKET_PATH:-/tmp/process-compose-${projectName}.sock}"

                # Check if socket file exists first
                if [ ! -e "$SOCKET" ]; then
                  echo "🔴 Process-compose is not running"
                  echo "   Expected socket: $SOCKET"
                  echo "   Socket file does not exist"
                  exit 1
                fi

                # Socket file exists, check if it's actually a socket
                if [ ! -S "$SOCKET" ]; then
                  echo "🔴 Process-compose socket issue"
                  echo "   Socket path: $SOCKET"
                  echo "   File exists but is not a socket"
                  exit 1
                fi

                # Socket exists and is a socket, test if it's responding
                if curl --silent --max-time 3 --unix-socket "$SOCKET" http://localhost/project/state >/dev/null 2>&1; then
                  # API is responding - process-compose is ready
                  echo "🟢 Process-compose is running and ready"
                  echo "   Socket: $SOCKET"
                  echo "   Project: ${projectName}"
                  
                  echo ""
                  echo "API Status:"
                  API_RESPONSE=$(curl --silent --max-time 2 --unix-socket "$SOCKET" http://localhost/project/state 2>/dev/null)
                  if [ -n "$API_RESPONSE" ]; then
                    echo "$API_RESPONSE" | ${pkgs.jq}/bin/jq -r '
                      "   Uptime: " + (.upTime/1000000000 | floor | tostring) + "s" +
                      "\n   Processes: " + (.runningProcessNum | tostring) + "/" + (.processNum | tostring) + " running" +
                      "\n   Version: " + .version' 2>/dev/null || echo "   API parsing failed"
                  else
                    echo "   API responded but no data received"
                  fi
                  exit 0
                else
                  # Socket exists but API not responding - process-compose is starting up
                  echo "🟡 Process-compose is starting up"
                  echo "   Socket: $SOCKET (exists but not ready)"
                  echo "   Project: ${projectName}"
                  echo "   Status: API not responding yet - still initializing"
                  exit 2
                fi
              '')
              (writeScriptBin "pc-attach" ''
                #!${pkgs.bash}/bin/bash
                if [ -n "''${PC_SOCKET_PATH:-}" ]; then
                  echo "🔗 Attaching to process-compose TUI..."
                  # process-compose attach will use PC_SOCKET_PATH automatically
                  process-compose attach
                else
                  echo "❌ PC_SOCKET_PATH not set"
                  echo "   Are you in the development shell? Try 'nix develop'"
                  exit 1
                fi
              '')
              (writeScriptBin "starship-process-compose" ''
                #!${pkgs.bash}/bin/bash
                # Ultra-fast starship module

                # Quick exit if not in nix environment
                [ -n "''${PROJECT_NAME:-}" ] || exit 1
                [ -n "''${PC_SOCKET_PATH:-}" ] || exit 1

                # Just check if socket file exists (faster than socket test)
                [ -e "''${PC_SOCKET_PATH}" ] && echo "💧❄️ ''${PROJECT_NAME}" || exit 1
              '')
              (writeScriptBin "flake-help" ''
                #!${pkgs.bash}/bin/bash
                echo -e "\n\033[1;34m${projectName} Development Commands:\033[0m"
                echo -e "\033[1;32mnix run\033[0m                 Start the development environment"
                echo -e "\033[1;32mstart\033[0m                   Start the development environment"
                echo -e "\033[1;32mstart-detached\033[0m          Start the development environment in background"
                echo -e "\033[1;32mpc-stop\033[0m                 Stop the current project's development environment"
                echo -e "\033[1;32mstop-all\033[0m                Stop ALL process-compose development environments"
                echo -e "\033[1;32mnix run .#demo\033[0m          Set up a new Drupal site, or start servers"
                echo -e "\033[1;32msetup-drupal\033[0m            Safely configure existing Drupal or create a new project"
                echo -e "\033[1;32msetup-settings\033[0m          Generate settings.php for DOCROOT (never clobbers)"
                echo -e "\033[1;32mstart-demo\033[0m              Set up a new Drupal site, or start servers"
                echo -e "\033[1;32mdrupal-download\033[0m         Download Drupal package (for manual/debug install)"
                echo -e "\033[1;32mdrupal-recipe\033[0m           Install site template via composer"
                echo -e "\033[1;32mdrupal-install\033[0m          Install Drupal with recipe/profile"
                echo -e "\033[1;32mstart-config\033[0m            Start servers and install Drupal from config - CLOBBERS EXISTING DATABASE"
                echo -e "\033[1;32mpc-status\033[0m               Check process-compose status and socket"
                echo -e "\033[1;32mpc-attach\033[0m               Attach to running process-compose TUI"
                echo -e "\033[1;32mxdrush\033[0m                  Run Drush with Xdebug enabled"
                echo -e "\033[1;32mxphpunit\033[0m                Run PHPUnit with Xdebug enabled"
                echo -e "\033[1;32mxdebug-profile-on\033[0m       Enable XDebug profiling (requires restart)"
                echo -e "\033[1;32mxdebug-profile-off\033[0m      Disable XDebug profiling (requires restart)"
                echo -e "\033[1;32mnix-settings\033[0m            Add/include settings.nix.php (done automatically with start)"
                echo -e "\033[1;32mrefresh-flake [path]\033[0m    Refresh the flake from Drupal.org or [path]"
                echo -e "\033[1;32msetup-starship-prompt\033[0m   Set up starship prompt to show process-compose status"
                echo -e "\033[1;32mphpunit-setup\033[0m           Create phpunit.xml configuration for testing"
                echo -e "\033[1;32mphpunit-module <name>\033[0m    Run PHPUnit tests for a specific module"
                echo -e "\033[1;32mphpunit-custom\033[0m          Run PHPUnit tests for all custom modules and themes"
                echo -e "\033[1;32mplaywright-setup\033[0m        Configure Playwright for browser testing (use in 'nix develop .#test')"
                echo -e "\033[1;32m?, ??, flake-help\033[0m       Show this help message (use '??' or 'flake-help' if '?' conflicts with other tools)"
                echo ""
                echo -e "Site URL: \033[1;33mhttp://${domain}:${port}\033[0m"
                echo -e "Socket: \033[1;33m''${PC_SOCKET_PATH:-/tmp/process-compose-${projectName}.sock}\033[0m"
              '')
              (writeScriptBin "?" ''
                #!${pkgs.bash}/bin/bash
                exec flake-help
              '')
              (writeScriptBin "??" ''
                #!${pkgs.bash}/bin/bash
                exec flake-help
              '')
              # Add zip for composer to avoid warnings about corrupted archives
              unzip
              # Add curl for API communication with process-compose
              curl
            ]) ++ localPackages;
            DRUSH_OPTIONS_URI = "http://${domain}:${port}";
            DRUPAL_URI = "http://${domain}:${port}";

            shellHook = ''
              export DRUPAL_FLAKE_SERVICES_DISABLED="''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}"
              export PROJECT_ROOT="$PWD"
              export PROJECT_ROOT_REL="${projectRoot}"
              export PROJECT_NAME="${projectName}"
              export PATH="$PWD/vendor/bin:$PWD/bin:$PATH"
              export DB_SOCKET="$PWD/${dbSocket}"
              export PC_SOCKET_PATH="/tmp/process-compose-${projectName}.sock"
              export PROCESS_COMPOSE_SOCKET="$PC_SOCKET_PATH"  # Backward compatibility
              export PC_STATUS_FILE="/tmp/pc-running-${projectName}"

              # Disable TUI in CI environments using process-compose's built-in env var
              if [ -n "''${CI:-}" ] || [ -n "''${GITLAB_CI:-}" ] || [ -n "''${GITHUB_ACTIONS:-}" ]; then
                export PC_DISABLE_TUI=1
              fi

              # PHPUnit environment variables
              export DOMAIN="${domain}"
              export PORT="${port}"
              export DOCROOT="${docroot}"
              export SIMPLETEST_BASE_URL="http://${domain}:${port}"
              export SIMPLETEST_DB="mysql://drupal@localhost/drupal?unix_socket=$PWD/${dbSocket}"

              if [ -z "''${IN_DRUPAL_FLAKE_TEST_SHELL:-}" ]; then
                node() {
                  echo "node is not available in the default dev shell. Use 'nix develop .#test'."
                  return 127
                }
              fi

              # Additional shell hook configuration from local extensions
              ${localExtensions.extraShellHook or ""}

              >&2 echo "Entering development environment for ${projectName}"
              case "''${DRUPAL_FLAKE_SERVICES_DISABLED:-0}" in
                1|true|TRUE|yes|YES|on|ON)
                  >&2 echo "CLI-only mode: drupal-flake service startup is disabled."
                  ;;
              esac
              >&2 echo "Use '?', '??', or 'flake-help' to see the commands provided in this flake."
            '';
          };

          # Test shell for Puppeteer and Playwright browser testing (node + browser detection)
          devShells.test = pkgs.mkShellNoCC {
            inputsFrom =
              [ config.process-compose."default".services.outputs.devShell ];
            nativeBuildInputs = [ pkgs.nodejs_24 ]
              # playwright-driver.browsers provides NixOS-patched Chromium/Firefox/WebKit
              # On NixOS this is required; on other Linux it's a fallback if no system browser found
              ++ lib.optionals pkgs.stdenv.isLinux [ pkgs.playwright-driver.browsers ];
            DRUSH_OPTIONS_URI = "http://${domain}:${port}";
            DRUPAL_URI = "http://${domain}:${port}";
            PUPPETEER_SKIP_CHROMIUM_DOWNLOAD = "1";
            # Prevent Playwright from downloading its own browser copies
            PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";
            PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "true";

            shellHook = ''
              export DRUPAL_FLAKE_SERVICES_DISABLED="''${DRUPAL_FLAKE_SERVICES_DISABLED:-${servicesDisabledValue}}"
              export PROJECT_ROOT="$PWD"
              export PROJECT_ROOT_REL="${projectRoot}"
              export PROJECT_NAME="${projectName}"
              export PATH="$PWD/vendor/bin:$PWD/bin:$PATH"
              export IN_DRUPAL_FLAKE_TEST_SHELL=1
              export DB_SOCKET="$PWD/${dbSocket}"
              export PC_SOCKET_PATH="/tmp/process-compose-${projectName}.sock"
              export PROCESS_COMPOSE_SOCKET="$PC_SOCKET_PATH"  # Backward compatibility
              export PC_STATUS_FILE="/tmp/pc-running-${projectName}"

              # Disable TUI in CI environments using process-compose's built-in env var
              if [ -n "''${CI:-}" ] || [ -n "''${GITLAB_CI:-}" ] || [ -n "''${GITHUB_ACTIONS:-}" ]; then
                export PC_DISABLE_TUI=1
              fi

              # PHPUnit environment variables
              export DOMAIN="${domain}"
              export PORT="${port}"
              export DOCROOT="${docroot}"
              export SIMPLETEST_BASE_URL="http://${domain}:${port}"
              export SIMPLETEST_DB="mysql://drupal@localhost/drupal?unix_socket=$PWD/${dbSocket}"

              # Puppeteer: prefer system Chrome/Chromium
              export PUPPETEER_SKIP_CHROMIUM_DOWNLOAD=1

              if [ -z "''${PUPPETEER_EXECUTABLE_PATH:-}" ]; then
                BROWSER_PATH=""
                if [ "$(uname)" = "Darwin" ]; then
                  for candidate in \
                    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
                    "/Applications/Chromium.app/Contents/MacOS/Chromium"; do
                    if [ -x "$candidate" ]; then
                      BROWSER_PATH="$candidate"
                      break
                    fi
                  done
                elif [ -n "''${WSL_DISTRO_NAME:-}" ] || grep -qi "microsoft" /proc/version 2>/dev/null; then
                  for candidate in \
                    "/mnt/c/Program Files/Google/Chrome/Application/chrome.exe" \
                    "/mnt/c/Program Files (x86)/Google/Chrome/Application/chrome.exe" \
                    "/mnt/c/Program Files/Chromium/Application/chromium.exe" \
                    "/mnt/c/Program Files (x86)/Chromium/Application/chromium.exe"; do
                    if [ -x "$candidate" ]; then
                      BROWSER_PATH="$candidate"
                      break
                    fi
                  done
                else
                  for candidate in \
                    "$(command -v google-chrome-stable 2>/dev/null)" \
                    "$(command -v chromium-browser 2>/dev/null)" \
                    "$(command -v chromium 2>/dev/null)" \
                    "/usr/bin/google-chrome-stable" \
                    "/usr/bin/chromium-browser" \
                    "/usr/bin/chromium" \
                    "/snap/bin/chromium"; do
                    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
                      BROWSER_PATH="$candidate"
                      break
                    fi
                  done
                fi

                if [ -n "$BROWSER_PATH" ]; then
                  export PUPPETEER_EXECUTABLE_PATH="$BROWSER_PATH"
                else
                  echo "⚠️  No system Chrome/Chromium found. Install Chrome or Chromium and set PUPPETEER_EXECUTABLE_PATH."
                fi
              fi

              # Playwright: prefer existing system browser; always set BROWSERS_PATH for tools (ffmpeg, etc.)
              # Override by setting PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH or PLAYWRIGHT_BROWSERS_PATH before entering shell
              if [ -z "''${PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH:-}" ] && [ -z "''${PLAYWRIGHT_BROWSERS_PATH:-}" ]; then
                if [ "$(uname)" = "Darwin" ]; then
                  for candidate in \
                    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
                    "/Applications/Chromium.app/Contents/MacOS/Chromium" \
                    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"; do
                    if [ -x "$candidate" ]; then
                      export PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH="$candidate"
                      break
                    fi
                  done
                elif [ -n "''${WSL_DISTRO_NAME:-}" ] || grep -qi "microsoft" /proc/version 2>/dev/null; then
                  for candidate in \
                    "/mnt/c/Program Files/Google/Chrome/Application/chrome.exe" \
                    "/mnt/c/Program Files (x86)/Google/Chrome/Application/chrome.exe"; do
                    if [ -x "$candidate" ]; then
                      export PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH="$candidate"
                      break
                    fi
                  done
                else
                  # Linux: try system Chrome/Chromium first (works on NixOS if chromium is in PATH)
                  for candidate in \
                    "$(command -v google-chrome-stable 2>/dev/null)" \
                    "$(command -v google-chrome 2>/dev/null)" \
                    "$(command -v chromium-browser 2>/dev/null)" \
                    "$(command -v chromium 2>/dev/null)"; do
                    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
                      export PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH="$candidate"
                      break
                    fi
                  done
                fi
              fi
              # Always set BROWSERS_PATH for Nix-provided tools (ffmpeg, etc.) unless already set
              if [ -z "''${PLAYWRIGHT_BROWSERS_PATH:-}" ]; then
                export PLAYWRIGHT_BROWSERS_PATH="${lib.optionalString pkgs.stdenv.isLinux "${pkgs.playwright-driver.browsers}"}"
              fi
              if [ -n "''${PLAYWRIGHT_BROWSERS_PATH:-}" ] && [ -n "''${PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH:-}" ]; then
                echo "   Playwright browser:  ''${PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH}"
                echo "   Playwright tools:    ''${PLAYWRIGHT_BROWSERS_PATH}"
              elif [ -n "''${PLAYWRIGHT_BROWSERS_PATH:-}" ]; then
                echo "   Playwright browsers: ''${PLAYWRIGHT_BROWSERS_PATH}"
              elif [ -n "''${PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH:-}" ]; then
                echo "   Playwright browser:  ''${PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH}"
              else
                echo "⚠️  Playwright: no browser configured. Set PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH manually."
              fi

              # Additional shell hook configuration from local extensions
              ${localExtensions.extraShellHook or ""}

              >&2 echo "Entering test environment for ${projectName}"
              >&2 echo "Use '?', '??', or 'flake-help' to see the commands provided in this flake."
            '';
          };
        };
    };
}
