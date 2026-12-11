# Drupal Flake

A Nix-native way to get started with Drupal development. This is in early stages and not fully functional yet.

## Flake location
The main location for this flake is now on Drupal.org - please file issues at https://www.drupal.org/project/drupal_flake. It is also mirrored at Github, at https://github.com/freelock/drupal-flake .

Any of the following will work to run or download this flake:

- git+https://git.drupalcode.org/project/drupal_flake#demo
- gitlab:project/drupal_flake?host=git.drupalcode.org#demo
- github:freelock/drupal-flake#demo

## What works

Currently this flake:

- Uses Process Compose to launch:
  - A MariaDB server
  - Nginx
  - PHP-FPM
  - Drupal CMS install script
  - Script to add a setting.nix.php to connect to the MariaDB server
- Uses a .env file to specify project name, port, PHP version, docroot
- Provides a devShell that sets up drush to work with the installed site
- Provides xDebug configured to work with a trigger (e.g. a browser xdebug helper extension)
- Provides a template to make it easy to install and configure in an existing Drupal project


## Demo run target

You can install a minimal installation of Drupal CMS with a single command, without even cloning this repo!

```
nix run git+https://git.drupalcode.org/project/drupal_flake#demo
```
On my machine with warmed caches, this takes about 2 1/2 minutes to download Drupal CMS, provision a dev runtime environment, install Drupal, and open your browser to the new site.

In the shell you run this in, the "init" task will print the admin username and password.

## Config run target

If this flake is added to an existing project, you can install the site from config using `nix run .#config`. Or if you enter the dev-shell, there's a shortcut - `start-config`.

Note that this will clobber the existing database and do a fresh install from config. The config sync directory does need to be set correctly in $settings.

## Install locally

You can run this locally by installing the template:

```
nix flake init -t git+https://git.drupalcode.org/project/drupal_flake
nix run .#demo
```
This will install a fresh copy of Drupal CMS if you don't have one, and launch it all in one go!

The demo setup is skipped if the web/index.php file already exists -- it then just starts up the servers, so this is entirely non-destructive and safe to run.

### Set up a project from the dev shell

For a fresh directory, use a Git-backed flake before starting services. Otherwise Nix may try to copy the whole directory on reevaluation, including the live MySQL socket under `data/`, which fails with `mysql.sock has an unsupported type`.

```bash
git init
printf '\n/.direnv/\n/data/\n' >> .gitignore
git add .gitignore .envrc flake.nix flake.lock .services
```

No commit is needed for Nix to see staged files. Keep `data/` and `.direnv/` untracked.

Run `setup-drupal` after entering `nix develop`. It safely chooses between configuring existing Drupal code and creating a new project:

```bash
setup-drupal                         # Auto-detect existing code; otherwise create new
setup-drupal --existing             # Require existing Drupal code
setup-drupal --new --package drupal/recommended-project
setup-drupal --new --php-version php85 --site-name example --port 9080
setup-drupal --new --target cms      # Latest stable Drupal CMS (default, currently D11)
setup-drupal --new --target drupal11 # Latest stable Drupal 11
setup-drupal --new --target drupal12 # Latest stable Drupal 12, PHP 8.5
setup-drupal --new --target mercury-styler # D12 + Canvas + Mercury Styler, PHP 8.5
setup-drupal --non-interactive       # Accept defaults without prompts
```

After setup, exit and re-enter `nix develop` (or run `direnv reload`) so the shell uses the selected PHP version and site settings. Then run `start-detached` and check `pc-status`. `setup-drupal` prepares the files; for a new site, open the printed URL to finish the Drupal installer. The database must be running before attempting any install with Drush.

For a Drupal 12 site using the flake's MariaDB server, wait for the database to be ready before opening the browser installer. The generated `settings.nix.php` supplies the Unix-socket connection once the socket exists. Drupal 12.0's `vendor/bin/dr install` is a SQLite quick installer and cannot install into this MariaDB setup.

`--existing` and `--new` are mutually exclusive. Existing mode searches the `DOCROOT` from `.env`, then `web`, then the project root. It refuses to run when Drupal code is absent and never runs Composer or moves project files. Conversely, `--new` refuses to run when Drupal code is already present.

By default, both modes preserve an existing `.env` and append only missing drupal-flake settings. Use `--force-env` only when you intentionally want to replace `.env` from `.env.example`. The original positional interface remains available:

```bash
setup-drupal [DRUPAL_PACKAGE] [PHP_VERSION] [SITE_NAME]
```

Run `setup-drupal --help` for all options. `setup-settings` also accepts `--docroot <path>` and otherwise reads `DOCROOT` from `.env` before falling back to `web`.

### Targeting a Drupal core version

The interactive menu offers Drupal CMS (the default), Drupal 11, Drupal 12, Commerce Kickstart, and Drupal 12 with Mercury Styler, plus a custom package option. For scripted use, `--target cms|drupal11|drupal12|mercury-styler` selects a starting point without a package prompt. Named targets override `DRUPAL_PACKAGE` from `.env`, cannot be combined with `--package`, a positional package, or `--core`, and only apply to new projects. Existing `.env` PHP values are still preserved and checked for compatibility.

Pass `--core` to pick a Drupal core instead of a package. It accepts a bare major or a full Composer constraint:

```bash
setup-drupal --new --core 11         # drupal/recommended-project:^11
setup-drupal --new --core 12         # drupal/recommended-project:^12 (stable, PHP 8.5)
setup-drupal --new --core '^11.2'
setup-drupal --new --core 12.0.0
```

A bare major becomes a `^MAJOR` constraint, so new point releases are picked up automatically without editing anything. Drupal 11 and Drupal 12 both use stable releases, without prerelease stability flags.

`--core` only applies to `--new`, and only to the project templates that are versioned in lockstep with core — `drupal/recommended-project`, `drupal/core-recommended`, and `drupal-composer/drupal-project`. Packages like `drupal/cms` and the Commerce Kickstart project are versioned independently of core, so combining them with `--core` is rejected. Drupal CMS is not yet compatible with Drupal 12; keep the default CMS target for the latest stable CMS on Drupal 11.

#### Drupal 12 with Mercury Styler

`--target mercury-styler` creates a stable Drupal 12 project and adds `drupal/canvas:^1.14`, `drupal/mercury:^1.0.6`, and `drupal/mercury_styler:^1.0`. It selects PHP 8.5, just like the plain Drupal 12 target. It does not start services or install a database.

Reload the dev shell, run `start-detached`, and finish the install in your browser. Drupal 12's browser installer defaults to **Standard** and may skip the profile picker. If the installation finishes but the first page fails to load, try `vendor/bin/dr cr` from the project root. Then run:

```bash
vendor/bin/dr ex:install mercury_styler -y
vendor/bin/dr mercury-styler:list
vendor/bin/dr mercury-styler:generate tangram my_theme --name="My Site"
vendor/bin/dr mercury-styler:install my_theme
```

Choose any listed style instead of `tangram`, or preview the styles at **Appearance**. The install command makes the generated theme the default and imports its sample page. Mercury itself need not be enabled. The generated theme is yours to maintain; Mercury Styler does not update it.

See [Mercury Styler](https://www.drupal.org/project/mercury_styler) and [Gábor's Drupal 12 overview](https://www.hojtsy.hu/blog/2026-dec-11/drupal-12-plainest-drupal-release-ever-and-most-exciting-one). Canvas AI, OAuth/Workbench, and some other integrations are not yet Drupal 12 compatible; this target only adds the base Canvas/Styler stack.

#### Pre-release cores

Core majors without a stable release cannot be installed by a plain `composer create-project`, because Composer refuses pre-release versions by default. For future majors (currently 13+) or explicitly requested prerelease core versions, `setup-drupal`:

- appends the inline `@alpha` stability flag to the package, so the value stored in `DRUPAL_PACKAGE` keeps working anywhere else it is used
- passes `--stability=alpha` to `composer create-project`. `alpha` is the lowest level above `dev`, which matters: `dev` would also admit development branches such as `13.0.x-dev`, and those carry a higher version than the tagged release, so they would win the solve instead of it
- restricts the PHP choice to versions that core supports. The interactive flow asks for the package first, then offers only compatible PHP versions; Drupal 12 needs PHP 8.5, so it is selected without a prompt. A `--php-version` or `.env` value that is too old is refused rather than letting Composer fail with an opaque solver message

Composer records `minimum-stability` and `prefer-stable` in the `composer.json` it generates, so the follow-up `composer install` needs no extra flags and dependencies that do have stable releases stay on them. As beta and stable are released, the same major constraint picks them up with no change to the command. The PHP requirement for future majors is not yet known; select a suitable version explicitly and let Composer validate it.

Set `DEMO_STABILITY=alpha` if you point `nix run .#demo` or `start-demo` at a pre-release package; those paths do not infer stability from the package name.

## Setting name, port, domain

With the flake installed locally, you can now set the base project name, port, domain, PHP version, and Drupal package to install using env vars, with --impure. This works on the command line ahead of nix run.

```
PROJECT_NAME=myproject PORT=9901 DRUPAL_PACKAGE=drupal/recommended-project:^10.4 nix run --impure .#demo
```

You can set these variables in a .env file - but this is subject to how Nix Flakes handle files -
if you are in a git directory, the .env file needs to be added to git or else Nix will ignore it entirely.

Copy the .env.example to .env and edit as desired.

### Note on domain, port

To be able to resolve your site to localhost, you may need to add an entry to your /etc/hosts file. The DDev project has created a wildcard DNS that allows anything that ends in *.ddev.site to resolve to localhost. So by default the domain is set to the PROJECT_NAME.ddev.site, which should always work.

Ports must be higher than 1024, or else you need some sort of root access to be able to use them.

### PHP Versions

You can specify the PHP version to use by setting the `PHP_VERSION` environment variable or adding it to your `.env` file:

```
PHP_VERSION=php85  # Default
```

Available PHP versions include:
- php74 (from a pinned nixpkgs commit: 6e3a86f2f73a466656a401302d3ece26fba401d9)
  - Legacy support for older Drupal sites
  - Note: php74 does not include phpunit, php-codesniffer, and phpstan due to availability limitations
  - Includes the standalone drush command for older Drupal sites that use Drush 8
- php80, php82, php83, php84, php85 (from current nixpkgs/nixos-unstable, subject to upstream availability)
- php81 (from a pinned nixpkgs commit, rebuilt here as PHP 8.1.34)

PHP 8.5 is the default for new projects, including Drupal CMS and Drupal 11. Drupal 12 requires PHP 8.5. Explicit `PHP_VERSION` values in `.env` or the environment still select an older version when needed. Use `php81` for older supported projects that still need the 8.1 line, and `php74` only for legacy maintenance.

Selecting a PHP version in `setup-drupal` configures the next dev shell; it does not change the currently running interpreter. Setup checks the active PHP CLI before downloading a core-versioned project. If it is too old, exit the shell and run `env PHP_VERSION=php85 nix develop --impure`, then rerun setup. Reload the shell again after setup so services use the new project settings.

### Local Extensions

You can extend the development environment with additional PHP extensions, Nix packages, and custom tools by creating a `nix/local-extensions.nix` file:

1. **Copy the template**: `cp local-extensions.nix.example nix/local-extensions.nix`
2. **Customize as needed**: The template includes examples for:
   - **Extra PHP extensions** (Redis, Memcached, etc.)
   - **Development tools** (Node.js, Python packages, etc.) 
   - **Custom tools and scripts**
   - **Additional PATH entries** for PHP-FPM access

**WeasyPrint Example**: The template includes a complete WeasyPrint setup for PDF generation:
- Python environment with WeasyPrint and dependencies
- Wrapper script for easy command-line usage
- Test script to verify installation
- PATH configuration so PHP can access the WeasyPrint binary

The `nix/` directory is excluded from `refresh-flake` updates, so your customizations persist across flake updates.

## CLI-only server environments

Servers that use drupal-flake only to provide PHP, Composer, Drush, and related
CLI tooling should set:

```bash
DRUPAL_FLAKE_SERVICES_DISABLED=1
```

With this policy enabled, the dev shells and CLI tools remain available, while
`start`, `start-detached`, `start-demo`, `start-config`, `nix run`,
`nix run .#detached`, `nix run .#demo`, and `nix run .#config` refuse to launch
MariaDB, nginx, PHP-FPM, or installer processes. Automatic browser opening is
also disabled.

On an Ubuntu host, set the variable in `/etc/environment` for PAM-created login
and SSH sessions:

```text
DRUPAL_FLAKE_SERVICES_DISABLED=1
```

Log out and reconnect after changing `/etc/environment`. For an immediate
current-shell test, use `export DRUPAL_FLAKE_SERVICES_DISABLED=1`. If a CI agent
or other service enters the flake from systemd rather than a login session, add
`Environment=DRUPAL_FLAKE_SERVICES_DISABLED=1` to that service's unit override.

The explicitly internal `demo-static-internal` process-compose package remains
an implementation detail and should not be invoked directly. Public commands
and apps are the supported operator interface.

## Commands available in Dev Shell

### Development Commands:
**Basic Commands:**
- `nix run` - Start the development environment (interactive)
- `start` - Start the development environment (interactive)
- `start-detached` - Start the development environment in background
- `nix run .#demo` - Set up a new Drupal site, or start servers
- `start-demo` - Set up a new Drupal site, or start servers
- `start-config` - Start servers and install Drupal from config - **CLOBBERS EXISTING DATABASE**

**Process Management:**
- `pc-status` - Check if process-compose is running and show status
- `pc-attach` - Attach to running process-compose TUI (detach with F10)
- `pc-stop` - Stop the current project's development environment
- `stop-all` - Stop ALL process-compose development environments

**Development Tools:**
- `xdrush` - Run Drush with Xdebug enabled
- `nix-settings` - Add/include settings.nix.php (done automatically with start)
- `refresh-flake [path]` - Refresh the flake from Drupal.org or [path]
- `setup-starship-prompt` - Configure starship prompt to show process-compose status
- `?` - Show help message with all available commands

### Testing Commands

**PHPUnit** (available in the default dev shell):
- `phpunit-setup` - Create `phpunit.xml` for Drupal unit/kernel/functional tests
- `phpunit-module <name>` - Run PHPUnit tests for a specific module
- `phpunit-custom` - Run PHPUnit tests for all custom modules and themes

**Playwright browser testing** requires entering the test shell first:

```bash
nix develop .#test
playwright-setup          # generate playwright.config.cjs and example test
npm install --save-dev @playwright/test
npx playwright test
npx playwright show-report data/playwright-report
```

The test shell (`nix develop .#test`) automatically configures the browser:

| Platform | Browser source |
|----------|----------------|
| macOS | Detects Chrome.app / Chromium.app / Edge.app |
| WSL | Detects Windows Chrome at `/mnt/c/…` |
| NixOS / Linux (chromium in PATH) | Uses that Nix-patched binary |
| NixOS / Linux (no system browser) | Falls back to `pkgs.playwright-driver.browsers` |

`PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1` is always set, so Playwright never tries to
download its own browsers. Override the detected browser by setting
`PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH` or `PLAYWRIGHT_BROWSERS_PATH` before entering the shell.

#### Playwright version pinning

`pkgs.playwright-driver.browsers` from nixpkgs may not match the exact version of
`@playwright/test` installed in your project. If you need exact version alignment,
two community flakes wrap the right browsers for each npm release:

- **[halfwhey/nix-playwright-nightly](https://github.com/halfwhey/nix-playwright-nightly)**
  — supports x86_64-linux, aarch64-linux, and macOS (arm64); nightly CI builds; pre-built
  browsers pushed to Cachix so you don't build from source:

  ```nix
  inputs.playwright.url = "github:halfwhey/nix-playwright-nightly";
  # then in nativeBuildInputs:
  playwright.packages.${system}.playwright-node
  ```

- **[pietdevries94/playwright-web-flake](https://github.com/pietdevries94/playwright-web-flake)**
  — version-tagged releases for Linux; select any pinned version:

  ```bash
  nix shell github:pietdevries94/playwright-web-flake/1.50.0#playwright-test
  ```

Both expose `PLAYWRIGHT_BROWSERS_PATH` automatically on their wrapped binaries, so no
additional env-var setup is needed when using them.

### Starship Prompt Integration

If you use [Starship](https://starship.rs/) for your shell prompt, run `setup-starship-prompt` to configure a status indicator that shows:
- `💧❄️ project-name` when process-compose is running for the current project
- Nothing when process-compose is not running

This gives you instant visual feedback about your development environment status across all shell sessions and subdirectories.

## Development Workflow

### Background Mode (Recommended)

For the best development experience, use the background mode:

1. **Start detached**: `start-detached` - Runs services in background
2. **Check status**: `pc-status` - Verify everything is running and get connection info
3. **Code away**: Your starship prompt shows when services are active
4. **Attach when needed**: `pc-attach` - Connect to the TUI to see logs or manage processes
5. **Stop cleanly**: `pc-stop` - Stop just this project's services

### Interactive Mode

For debugging or learning:

1. **Start interactive**: `start` or `nix run` - Shows TUI immediately
2. **Use F10 to detach** - Keeps services running in background
3. **Use `pc-attach`** to reconnect to the TUI

### Multiple Projects

You can run multiple projects simultaneously on different ports:
- Each project gets its own socket and status file
- `pc-stop` stops only the current project
- `stop-all` stops everything (nuclear option)
- Starship shows the current project's status

## Next up

This is currently working well, and has a nice developer experience. Here are some things we are considering for the future.

1. Add other supporting tools to the devShell -- scripts to import recipes/default content, import/pull databases, etc
2. SSL certs - possibly switch to Caddy
3. Helper to run on standard ports (80, 443)
4. Additional services -
  - Solr
  - PhpMyAdmin
  - Mailpit
  - Redis
5. Build - Create a Docker image, VM, or Nix Package
