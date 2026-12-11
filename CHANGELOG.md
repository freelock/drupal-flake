# Changelog

## Unreleased

### Feat

- **setup-drupal**: Add named targets for stable Drupal CMS (the default), Drupal 11, Drupal 12, and Drupal 12 with Canvas and Mercury Styler. Drupal 12 selects PHP 8.5; Mercury Styler setup prints theme-generation commands using core's `dr` CLI. ([#3645891](https://www.drupal.org/project/drupal_flake/issues/3645891))
- **setup-drupal**: Support core version constraints and compatible PHP selection, including tagged prereleases for future core majors. ([#3626619](https://www.drupal.org/project/drupal_flake/issues/3626619))
- **setup-drupal**: Safely configure existing projects or create new ones, preserving existing code and `.env` values unless explicitly overridden. ([#3619760](https://www.drupal.org/project/drupal_flake/issues/3619760))
- **services**: Add `DRUPAL_FLAKE_SERVICES_DISABLED` to block service startup on CLI-only hosts while keeping development tools available. ([#3619762](https://www.drupal.org/project/drupal_flake/issues/3619762))
- **scripts**: helper scripts for development of this flake
- **drush**: set the options uri for drush
- **nix-settings**: configure database settings on existing sites
- **phpPackages**: add phpstan, php-codesniffer, imagick
- **template**: add a default template to install this flake locally
- **drupalPackage**: select a drupal package to install other than drupal/cms
- **.env**: use environment variables to set default values
- **nix-run**: make nix run work without being in the devShell
- **demo**: download and install Drupal CMS as a nix run target

### Fix

- **setup-drupal**: Check the active PHP CLI before creating a core-versioned project, avoiding partial Drupal 12 setups when the current shell still runs PHP 8.4.
- **services**: Launch the already-evaluated service package from `start` and `start-detached` instead of rerunning Nix, avoiding source snapshots of live MySQL sockets. ([#3645895](https://www.drupal.org/project/drupal_flake/issues/3645895))
- **drupal-install**: Restore managed Nix database settings after installation without truncating `settings.php`, with regression coverage.
- **ci**: Improve GitLab test reliability, propagate download and installer failures, and add installer regression coverage. ([#3538838](https://www.drupal.org/project/drupal_flake/issues/3538838))
- **xdrush**: Fix executable discovery and Xdebug invocation for project-local and legacy standalone Drush.
- **nginx**: support large headers for drupal dev, extend timeout for debug
- **shellHook**: Fix quoting on shellHook
- **nginx**: fix always binding to port 8080
- **mysql**: make project portable - look up current path

### Maintenance

- **php**: Default new dev shells, service modules, and setup prompts to PHP 8.5 while preserving explicit PHP version choices.
- **php**: Refresh flake locks for recent PHP releases and security updates.
- **nodejs**: Update the development runtime to Node.js 24.

## 0.0.1 (2025-04-06)

### Feat

- **start-config**: Add an install from config run target, and set more consistent script names
- **settings**: Make nix include more compatible with non-flake environments
- **xdrush**: New command to trigger an xdebug session with drush
- **php-fpm**: Add phpEnv paths to environment for php-fpm
- **refresh-flake**: Add refresh-flake to devshell
- **scripts**: helper scripts for development of this flake
- **drush**: set the options uri for drush
- **nix-settings**: configure database settings on existing sites
- **phpPackages**: add phpstan, php-codesniffer, imagick
- **template**: add a default template to install this flake locally
- **drupalPackage**: select a drupal package to install other than drupal/cms
- **.env**: use environment variables to set default values
- **nix-run**: make nix run work without being in the devShell
- **demo**: download and install Drupal CMS as a nix run target

### Fix

- **mysql**: Set recommended transaction_isolation setting
- **phpfpm**: Set pool to pass in env vars so project browser can get the path
- **phpfpm**: Send environment option instead of incorrect env option
- **refresh-flake**: Set PROJECT_ROOT to project directory, not store directory
- **site:install**: Explicitly add vendor/bin to path
- **site:install**: use full path to drush to fix remote installations
- **nginx**: support large headers for drupal dev, extend timeout for debug
- **shellHook**: Fix quoting on shellHook
- **nginx**: fix always binding to port 8080
- **mysql**: make project portable - look up current path
