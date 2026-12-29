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
}
