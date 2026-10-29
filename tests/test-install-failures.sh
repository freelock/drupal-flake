#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/site/web/sites/default" "$WORK/site/data"
cat "$ROOT/template/.services/lib/common.sh" \
  "$ROOT/template/.services/bin/drupal-download" > "$WORK/bin/drupal-download"
cat > "$WORK/bin/php" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$WORK/bin/composer" <<'EOF'
#!/usr/bin/env bash
echo "Composer fixture failed" >&2
exit 23
EOF
chmod +x "$WORK/bin/"*
export PATH="$WORK/bin:$PATH"
cd "$WORK/site"

echo "Test: a Composer failure is not hidden by tee"
if drupal-download drupal/cms >"$WORK/download.log" 2>&1; then
  echo "Failed Composer download was reported as successful" >&2
  exit 1
fi
grep -Fq 'Download failed' "$WORK/download.log"
! grep -Fq 'Download completed successfully' "$WORK/download.log"

printf '<?php\n' > web/sites/default/settings.php
mkdir -p vendor/bin
cat > vendor/bin/drush <<'EOF'
#!/usr/bin/env bash
case "$1" in
  status) exit 0 ;;
  site:install) echo "Drush fixture failed" >&2; exit 23 ;;
  *) echo "Unexpected Drush command" >&2; exit 1 ;;
esac
EOF
chmod +x vendor/bin/drush
cat > "$WORK/bin/nix-settings" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$WORK/bin/nix-settings"

echo "Test: a Drush install failure is not hidden by tee"
if bash "$ROOT/template/.services/bin/drupal-install" >"$WORK/install.log" 2>&1; then
  echo "Failed Drush installation was reported as successful" >&2
  exit 1
fi
grep -Fq 'Installation failed' "$WORK/install.log"
! grep -Fq 'Installation successful' "$WORK/install.log"
echo "PASS: installation helpers propagate Composer and Drush failures"

echo "Test: successful installation removes Drush's appended database override"
cat > "$WORK/bin/nix-settings" <<EOF
#!/usr/bin/env bash
exec bash "$ROOT/template/.services/bin/nix-settings" "\$@"
EOF
cat > vendor/bin/drush <<'EOF'
#!/usr/bin/env bash
case "$1" in
  status) exit 0 ;;
  site:install)
    cp web/sites/default/settings.php pre-install.php
    # Drush appends connection settings after the Nix include. These can lose
    # the Unix socket and must not override the managed connection at runtime.
    cat >> web/sites/default/settings.php <<'PHP'
$databases['default']['default'] = ['host' => 'localhost', 'database' => 'drupal'];
PHP
    ;;
  cache:rebuild|uli) exit 0 ;;
  *) exit 1 ;;
esac
EOF
export PROJECT_NAME=drupal-demo
bash "$ROOT/template/.services/bin/drupal-install" >"$WORK/success.log" 2>&1
cmp pre-install.php web/sites/default/settings.php
test ! -e web/sites/default/settings.php.backup
grep -Fq 'settings.nix.php' web/sites/default/settings.php
echo "PASS: successful installation preserves managed settings without database overrides"
