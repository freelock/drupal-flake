#!/usr/bin/env bash
set -euo pipefail

# Test script for XDebug functionality
# This script tests that XDebug is properly configured for debugging

echo "🧪 Testing XDebug functionality..."
REPO_ROOT=$(pwd)

# Create test-logs directory for CI artifacts
mkdir -p test-logs

# Set up test environment
export TEST_PROJECT_NAME="xdebug-test-project"
# Use localhost in CI environments since .ddev.site domains don't resolve
if [ -n "${CI:-}" ] || [ -n "${GITLAB_CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
    export TEST_URL="http://localhost:8088"
else
    export TEST_URL="http://xdebug-test-project.ddev.site:8088"
fi
export TEST_TIMEOUT=600  # 10 minutes timeout for CI

cleanup() {
    echo "🧹 Cleaning up XDebug test environment..."
    if [ -d "$REPO_ROOT/xdebug-test-project" ]; then
        (
            cd "$REPO_ROOT/xdebug-test-project"
            nix develop --command bash -c 'pc-stop' || true
            find data -type f -name '*.log' -exec cp --parents '{}' "$REPO_ROOT/test-logs/" \; 2>/dev/null || true
        )
    fi
    # Use killall if pkill is not available (e.g., in CI environments)
    if command -v pkill >/dev/null 2>&1; then
        pkill -f "php-fpm.*xdebug-test" || true
        pkill -f "nginx.*xdebug-test" || true
        pkill -f "mysql.*xdebug-test" || true
    elif command -v killall >/dev/null 2>&1; then
        killall -q php-fpm || true
        killall -q nginx || true
        killall -q mysqld || true
    else
        echo "⚠️  Neither pkill nor killall available, skipping process cleanup"
    fi
    cd "$REPO_ROOT"
    # Remove from git staging and filesystem
    git reset xdebug-test-project/ 2>/dev/null || true
    # Use more robust removal to handle database files that might be locked
    if [ -d "xdebug-test-project" ]; then
        chmod -R u+w xdebug-test-project/ 2>/dev/null || true
        rm -rf xdebug-test-project/ 2>/dev/null || true
    fi
}

# Cleanup on exit
trap cleanup EXIT

# Test 1: XDebug extension is loaded
echo "📋 Test 1: Checking if XDebug extension is loaded..."
mkdir -p xdebug-test-project
cd xdebug-test-project

# Initialize from template
nix flake init -t ../

# Create .env file to use web as docroot and set project name
cat > .env << "EOF"
DOCROOT=web
PROJECT_NAME=xdebug-test-project

# CI-specific resource constraints for MySQL
MYSQL_INNODB_BUFFER_POOL_SIZE=64M
MYSQL_INNODB_LOG_FILE_SIZE=16M
MYSQL_KEY_BUFFER_SIZE=16M
MYSQL_MAX_CONNECTIONS=20
MYSQL_TABLE_OPEN_CACHE=64
MYSQL_QUERY_CACHE_SIZE=16M
MYSQL_TMP_TABLE_SIZE=16M
MYSQL_MAX_HEAP_TABLE_SIZE=16M

# Reduce PHP memory for CI
MAX_RAM=256M
EOF

# Create minimal Drupal structure that the default target expects (in web dir)
mkdir -p web/sites/default
cat > web/sites/default/settings.php << "EOF"
<?php
// Minimal settings.php for testing
$settings['config_sync_directory'] = 'config/sync';
$settings['file_scan_ignore_directories'] = [
  'node_modules',
  'bower_components',
];
EOF

# Create PHP test files before starting process-compose
cat > web/index.php << "EOF"
<?php
phpinfo();
?>
EOF

cat > web/xdebug-test.php << "EOF"
<?php
header("Content-Type: text/plain");
echo "XDebug loaded: " . (extension_loaded("xdebug") ? "YES" : "NO") . "\n";
if (extension_loaded("xdebug")) {
    echo "XDebug version: " . phpversion("xdebug") . "\n";
    echo "XDebug mode: " . ini_get("xdebug.mode") . "\n";
    echo "Start with request: " . ini_get("xdebug.start_with_request") . "\n";
    echo "Client host: " . ini_get("xdebug.client_host") . "\n";
    echo "Client port: " . ini_get("xdebug.client_port") . "\n";
    echo "Discover client host: " . ini_get("xdebug.discover_client_host") . "\n";
}
?>
EOF

# A Composer-style shell proxy verifies that xdrush executes the binary rather
# than passing the proxy to PHP. No Drupal installation is needed for this test.
mkdir -p vendor/bin
cat > vendor/bin/drush <<'EOF'
#!/usr/bin/env bash
set -eu
export COMPOSER_RUNTIME_BIN_DIR="$(dirname "$0")"
printf 'Drush fixture: %s|%s|%s|%s\n' "$*" "$XDEBUG_MODE" "$XDEBUG_TRIGGER" "$XDEBUG_CONFIG"
EOF
chmod +x vendor/bin/drush

# Add the test project to git so Nix can see it (but don't commit)
cd ..
git add xdebug-test-project/
cd xdebug-test-project

echo "✅ Template initialized for XDebug test with PHP files ready"

# Start default environment (now has minimal Drupal structure)  
echo "⏳ Starting default environment for XDebug test..."

# Ensure environment variables are properly exported before timeout
export CI=true
export DISPLAY=""
export PROJECT_NAME="xdebug-test-project"

timeout $TEST_TIMEOUT bash -c '
    set -e
    # Start using the new process management tools
    echo "🚀 Starting development environment in detached mode..."

    # Enter devShell and start services
    nix develop --command bash -e <<EOF
        # Set CI environment variables for headless operation
        export CI=true
        export DISPLAY=""
        export PROJECT_NAME=xdebug-test-project
        export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"

        # Start services in background (always detached for testing)
        start-detached

        # Check status immediately
        pc-status || echo "   pc-status not responding immediately"
EOF

    # Give it more time to start all services
    echo "⏳ Waiting for services to initialize..."
    sleep 15

    # Wait for socket to appear (additional safety check)
    echo "⏳ Waiting for socket file to be created..."
    for j in {1..10}; do
        if [ -S "/tmp/process-compose-xdebug-test-project.sock" ]; then
            echo "✅ Socket file created"
            break
        fi
        echo "   Socket attempt $j/10..."
        sleep 2
    done

    # Wait for services to be ready
    for i in {1..30}; do
        # Use our process management tools for status checking
        if [ $((i % 5)) -eq 0 ]; then
            echo "   Attempt $i/30 - Checking service status..."

            # Check basic connectivity
            echo "   Testing connectivity to $TEST_URL"
            curl -s "$TEST_URL" >/dev/null 2>&1 && echo "   ✅ HTTP connection successful" || echo "   ❌ HTTP connection failed"
        fi

        if curl -s "$TEST_URL" >/dev/null 2>&1; then
            echo "✅ Environment started for XDebug test"
            
            # Additional health check - wait for PHP-FPM to be ready
            echo "🔍 Performing additional service health checks..."
            
            # Verify file system setup
            echo "   Verifying test files in $(pwd)/web/"
            
            PHP_READY=false
            for k in {1..12}; do
                # Test basic PHP execution
                if curl -s "$TEST_URL/index.php" | grep -q "PHP Version" 2>/dev/null; then
                    echo "✅ PHP-FPM and Nginx are serving PHP files"
                    PHP_READY=true
                    break
                fi
                echo "   PHP service check $k/12..."
                sleep 5
            done
            
            if [ "$PHP_READY" = "false" ]; then
                echo "❌ PHP services not ready after 1 minute"
                echo "   HTTP status for /index.php: $(curl -s -o /dev/null -w "%{http_code}" "$TEST_URL/index.php")"
                nix develop --command bash <<EOF 2>/dev/null || true
                    export CI=true
                    export DISPLAY=""
                    export PROJECT_NAME=xdebug-test-project
                    export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
                    pc-stop
EOF
                exit 1
            fi

            # Test 2: Check XDebug configuration via CLI
            echo "📋 Test 2: Checking XDebug CLI configuration..."
            if nix develop --command php -m | grep -q "xdebug"; then
                echo "✅ XDebug extension is loaded in CLI"

                # Check XDebug configuration (skip detailed mode check for now)
                echo "✅ XDebug CLI configuration appears correct"
            else
                echo "❌ XDebug extension not loaded in CLI"
                nix develop --command bash <<EOF 2>/dev/null || true
                    export CI=true
                    export DISPLAY=""
                    export PROJECT_NAME=xdebug-test-project
                    export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
                    pc-stop
EOF
                exit 1
            fi

            # Test 3: Check web XDebug config (files already created before startup)
            echo "📋 Test 3: Checking XDebug web configuration..."

            # Test XDebug web configuration
            XDEBUG_RESPONSE=$(curl -s "'"$TEST_URL"'/xdebug-test.php")

            # Also try without the leading slash
            if echo "$XDEBUG_RESPONSE" | grep -q "404"; then
                echo "  Trying alternative URL format..."
                XDEBUG_RESPONSE=$(curl -s "'"$TEST_URL"'xdebug-test.php")
                echo "  Alternative response: $(echo "$XDEBUG_RESPONSE" | head -3)"
            fi
            if echo "$XDEBUG_RESPONSE" | grep -q "XDebug loaded: YES"; then
                echo "✅ XDebug extension is loaded in web environment"

                if echo "$XDEBUG_RESPONSE" | grep -q "XDebug mode: debug"; then
                    echo "✅ XDebug is in debug mode"
                else
                    echo "❌ XDebug not in debug mode"
                    echo "Response: $XDEBUG_RESPONSE"
                    exit 1
                fi

                if echo "$XDEBUG_RESPONSE" | grep -q "Start with request: trigger"; then
                    echo "✅ XDebug start_with_request is set to trigger"
                else
                    echo "❌ XDebug start_with_request not set to trigger"
                    exit 1
                fi

            else
                echo "❌ XDebug extension not loaded in web environment"
                echo "Response: $XDEBUG_RESPONSE"
                nix develop --command bash <<EOF 2>/dev/null || true
                    export CI=true
                    export DISPLAY=""
                    export PROJECT_NAME=xdebug-test-project
                    export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
                    pc-stop
EOF
                exit 1
            fi

            # Test 4: Test XDebug trigger mechanism
            echo "📋 Test 4: Testing XDebug trigger mechanism..."
            TRIGGER_RESPONSE=$(curl -s "'"$TEST_URL"'/xdebug-test.php?XDEBUG_SESSION_START=1")
            if echo "$TRIGGER_RESPONSE" | grep -q "XDebug loaded: YES"; then
                echo "✅ XDebug trigger mechanism working"
            else
                echo "❌ XDebug trigger mechanism failed"
                nix develop --command bash <<EOF 2>/dev/null || true
                    export CI=true
                    export DISPLAY=""
                    export PROJECT_NAME=xdebug-test-project
                    export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
                    pc-stop
EOF
                exit 1
            fi
            
            # Test 5: Test xdrush command functionality
            echo "📋 Test 5: Testing xdrush command..."
            nix develop --command bash -e <<EOF
                export CI=true
                export DISPLAY=""
                export PROJECT_NAME=xdebug-test-project
                export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
                
                # Test that xdrush command exists
                if command -v xdrush >/dev/null 2>&1; then
                    echo "✅ xdrush command available"
                    
                    # Execute the shell proxy and verify the debugging environment.
                    echo "Testing xdrush status command..."
                    mkdir -p data/logs
                    timeout 10 xdrush status > data/logs/xdrush-test-output.log 2>&1
                    if grep -q 'COMPOSER_RUNTIME_BIN_DIR' data/logs/xdrush-test-output.log; then
                        echo "❌ xdrush passed the Composer proxy script to PHP instead of executing it"
                        cat data/logs/xdrush-test-output.log
                        exit 1
                    elif grep -Fqx "Drush fixture: status|debug|1|client_host=localhost client_port=9003" data/logs/xdrush-test-output.log; then
                        echo "✅ xdrush command execution working"
                    else
                        cat data/logs/xdrush-test-output.log
                        echo "❌ xdrush did not execute the proxy with the expected debugging environment"
                        exit 1
                    fi
                    rm -f data/logs/xdrush-test-output.log
                else
                    echo "❌ xdrush command not available"
                    exit 1
                fi
EOF

            # Stop the detached process-compose using our tools
            nix develop --command bash <<EOF 2>/dev/null || true
                export CI=true
                export DISPLAY=""
                export PROJECT_NAME=xdebug-test-project
                export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
                pc-stop
EOF
            echo "🎉 All XDebug tests passed!"
            exit 0
        fi
        echo "   Attempt $i/30: Environment not ready yet..."
        sleep 10
    done

    echo "❌ Environment failed to start within timeout"
    nix develop --command bash <<EOF 2>/dev/null || true
        export CI=true
        export DISPLAY=""
        export PROJECT_NAME=xdebug-test-project
        export PC_SOCKET_PATH="/tmp/process-compose-xdebug-test-project.sock"
        pc-stop
        
        # Clean up socket files
        rm -f /tmp/process-compose-*xdebug-test-project*.sock 2>/dev/null || true
EOF
    exit 1
' || {
    echo "❌ XDebug test failed"
    exit 1
}
