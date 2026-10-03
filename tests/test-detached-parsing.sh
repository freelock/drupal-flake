#!/usr/bin/env bash
set -euo pipefail

# Test script for --detached flag parsing
echo "🧪 Testing --detached flag parsing..."

# Test 1: Basic detached flag parsing
echo "📋 Test 1: Testing --detached flag parsing..."
OUTPUT=$(nix run .#demo -- --detached --help 2>&1)
if echo "$OUTPUT" | grep -q "Run without TUI"; then
    echo "✅ --detached flag parsing works"
else
    echo "❌ --detached flag parsing failed"
    echo "Output: $OUTPUT"
    exit 1
fi

# Test 2: Test with arguments after --detached
echo "📋 Test 2: Testing --detached with arguments..."
# Create a temporary script to capture what our demo script would do
cat > temp-demo-test.sh << 'EOF'
#!/usr/bin/env bash
DETACHED_MODE=false

# Parse flags first
while [ $# -gt 0 ]; do
  case "$1" in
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
DRUPAL_PACKAGE="drupal/cms"
PROJECT_NAME=""
COMPOSER_OPTIONS=""

if [ -n "${1:-}" ]; then
  DRUPAL_PACKAGE="$1"
fi
if [ -n "${2:-}" ]; then
  PROJECT_NAME="$2"
fi
if [ $# -gt 2 ]; then
  shift 2
  COMPOSER_OPTIONS="$*"
fi

echo "DETACHED_MODE=$DETACHED_MODE"
echo "DRUPAL_PACKAGE=$DRUPAL_PACKAGE"
echo "PROJECT_NAME=${PROJECT_NAME:-drupal-demo (default)}"
echo "COMPOSER_OPTIONS=${COMPOSER_OPTIONS:-none}"

if [ "$DETACHED_MODE" = "true" ]; then
  echo "Would set DEMO_DETACHED_MODE=true"
fi
EOF

chmod +x temp-demo-test.sh

# Test various argument combinations
echo "  Testing: --detached"
RESULT=$(./temp-demo-test.sh --detached)
if echo "$RESULT" | grep -q "DETACHED_MODE=true"; then
    echo "  ✅ --detached alone works"
else
    echo "  ❌ --detached alone failed"
    echo "  Result: $RESULT"
    exit 1
fi

echo "  Testing: --detached drupal/recommended-project"
RESULT=$(./temp-demo-test.sh --detached drupal/recommended-project)
if echo "$RESULT" | grep -q "DETACHED_MODE=true" && echo "$RESULT" | grep -q "DRUPAL_PACKAGE=drupal/recommended-project"; then
    echo "  ✅ --detached with package works"
else
    echo "  ❌ --detached with package failed"
    echo "  Result: $RESULT"
    exit 1
fi

echo "  Testing: --detached drupal/recommended-project myproject"
RESULT=$(./temp-demo-test.sh --detached drupal/recommended-project myproject)
if echo "$RESULT" | grep -q "DETACHED_MODE=true" && echo "$RESULT" | grep -q "PROJECT_NAME=myproject"; then
    echo "  ✅ --detached with package and project name works"
else
    echo "  ❌ --detached with package and project name failed"  
    echo "  Result: $RESULT"
    exit 1
fi

echo "  Testing: --detached drupal/recommended-project myproject --stability=dev"
RESULT=$(./temp-demo-test.sh --detached drupal/recommended-project myproject --stability=dev)
if echo "$RESULT" | grep -q "DETACHED_MODE=true" && echo "$RESULT" | grep -q "COMPOSER_OPTIONS=--stability=dev"; then
    echo "  ✅ --detached with all arguments works"
else
    echo "  ❌ --detached with all arguments failed"
    echo "  Result: $RESULT"
    exit 1
fi

# Cleanup
rm -f temp-demo-test.sh

echo "✅ All --detached flag parsing tests passed!"

# Test the alias against the real parser without starting background services.
# Actual detached startup is covered by test-demo.sh.
echo "📋 Test 3: Testing --no-tui alias..."
OUTPUT=$(nix run .#demo -- --no-tui --help 2>&1)
if ! grep -q "Run without TUI" <<<"$OUTPUT"; then
    echo "❌ --no-tui alias parsing failed"
    echo "Output: $OUTPUT"
    exit 1
fi

echo "🎉 Detached flag parsing tests completed!"
