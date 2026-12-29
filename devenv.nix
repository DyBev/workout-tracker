{ pkgs, lib, config, inputs, ... }:

let
  unstable = import
    (builtins.fetchTarball "https://github.com/NixOS/nixpkgs/archive/nixos-unstable.tar.gz")
    {
      inherit (pkgs) system;
      config.allowUnfree = true;
    };
in {
    packages = [
        pkgs.git
        pkgs.bun
        pkgs.awscli2
        unstable.opentofu
    ];

    dotenv.enable = true;

    languages.go.enable = true;
    languages.go.lsp.enable = true;

    languages.typescript.enable = true;
    languages.typescript.lsp.enable = true;

    enterShell = ''
        git --version
        go version
        go mod tidy
        bun install
        tofu --version
        aws --version
    '';

    enterTest = ''
        echo "Running tests"
        git --version | grep --color=auto "${pkgs.git.version}"
    '';

    processes = {
        web-client.exec = "npm run web";
        web-server.exec = "go run ./packages/server/main.go";
    };

    scripts.init-preview.exec = ''
        source .env
        BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD)
        PR_NUMBER=$(gh pr list | grep '$BRANCH_NAME' | sed 's/^\([0-9]\+\).*/pr-\1/')
        if [ -z "$PR_NUMBER" ]; then
          echo "Error: Could not extract PR number. Expected branch format: 'pr-<number>'. Got: '$PR_NUMBER'"
          exit 1
        fi
        cd ./infra/preview
        tofu init -var 'key=workout-tracker/pr-$PR_NUMBER/terraform.tfstate'
    '';

    scripts.plan-preview.exec = ''
        source .env
        cd ./infra/preview
        BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD)
        tofu plan \
            -var="branch_name=$BRANCH_NAME" \
            -var="route53_zone_id=$AWS_ROUTE53_ZONE_ID" \
            -var="domain_certificate_arn=$AWS_CERTIFICATE_ARN" \
            -var="cognito_user_pool_id=$AWS_USER_POOL_ID" \
            -var="cognito_user_pool_app_id=$AWS_USER_POOL_APP_ID" \
            -out="preview-plan.out"
    '';

    scripts.show-preview.exec = ''
        cd ./infra/preview
        tofu show preview-plan.out
    '';

    scripts.apply-preview.exec = ''
        cd ./infra/preview
        tofu apply -auto-approve preview-plan.out
    '';

    scripts.test.exec = ''
        CGO_ENABLED=0 go test ./...
    '';

    scripts.list-functions.exec = ''
        find "./functions" -mindepth 1 -maxdepth 1 -type d | while read dir; do
          if [ -d "$dir/handler" ]; then
            basename "$dir"
          fi
        done
    '';

    scripts.clean.exec = ''
        echo "🧹 Cleaning build artifacts..."
        rm -rf "./build"
        rm -rf "./test"
        mkdir -p ./build
        mkdir -p ./test
        echo "✅ Clean complete"
    '';

    scripts.web-build.exec = ''
        npm run build:web
    '';

    scripts.web-deploy-production.exec = ''
        web-build
        aws s3 sync packages/app/dist/ s3://workout-tracker-production-main
    '';

    scripts.web-deploy-preview.exec = ''
        web-build
        BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD | sed 's/[^a-zA-Z0-9]/-/g')
        BUCKETNAME=s3://workout-tracker-preview-dev-$BRANCH_NAME
        aws s3 sync packages/app/dist/ $BUCKETNAME
    '';

    scripts.build-lambda.exec = ''
        FUNCTION=''${FUNCTION:-}
        if [ -z \"$FUNCTION\" ]; then
          echo \"Error: FUNCTION environment variable must be set\"
          echo \"Usage: devenv exec build-lambda FUNCTION=functionName\"
          exit 1
        fi

        CMD_DIR="./functions"
        BUILD_DIR="./build"
        TEST_DIR="./test"
        mkdir -p "$TEST_DIR"

        echo "🧪 Testing $FUNCTION..."
        CGO_ENABLED=0 go test "$CMD_DIR/$FUNCTION/handler" -coverprofile=$TEST_DIR/$FUNCTION.out

        COVERAGE=$(go tool cover -func=$TEST_DIR/$FUNCTION.out | grep "total" | awk '{print $3}' | tr -d '%')
        if [ "''${COVERAGE%.*}" -lt 99 ]; then
          echo "Coverage is ''${COVERAGE}% — expected above 99%";
          exit 1;
        fi

        echo "🚀 Building $FUNCTION..."
        mkdir -p "$BUILD_DIR/$FUNCTION"

        CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build \
          -trimpath \
          -buildvcs=false \
          -ldflags="-buildid=" \
          -o "$BUILD_DIR/$FUNCTION/bootstrap" \
          "$CMD_DIR/$FUNCTION"

        chmod +x "$BUILD_DIR/$FUNCTION/bootstrap"
        (cd "$BUILD_DIR/$FUNCTION" && zip -r "../$FUNCTION.zip" bootstrap > /dev/null)
        echo "✅ Build complete: $BUILD_DIR/$FUNCTION.zip"
    '';

    scripts.build-all-lambdas.exec = ''
        CMD_DIR="./functions"
        BUILD_DIR="./build"
        FUNCTIONS=$(list-functions)
        FAILED_FUNCTIONS=""
        PASSED_FUNCTIONS=""

        echo "🚀 Building all Lambda functions in parallel..."
        echo "Found functions: $(echo $FUNCTIONS | tr '\n' ' ')"
        echo ""

        for FUNCTION in $FUNCTIONS; do
          (
            echo "Building: $FUNCTION"
            FUNCTION="$FUNCTION" build-lambda
          ) &
        done

        # Wait for all background jobs to complete
        EXIT_CODE=0
        for job in $(jobs -p); do
          wait $job || EXIT_CODE=1
        done

        if [ $EXIT_CODE -ne 0 ]; then
          echo "❌ Build failed for one or more functions"
          exit 1
        fi

        echo ""
        echo "✅ All Lambda functions built successfully!"
    '';
}
