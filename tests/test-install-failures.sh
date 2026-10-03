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
