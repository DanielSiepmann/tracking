{
  pkgs ? import <nixpkgs> { },
  php ? "php86",
}:

let
  phpEnv = pkgs.${php}.buildEnv {
    extraConfig = ''
      memory_limit = 4G
    '';
  };

  inherit(phpEnv.packages) composer;

  projectInstall = pkgs.writeShellApplication {
    name = "project-install";
    runtimeInputs = [
      phpEnv
      composer
    ];
    # .Build/schemas/ is tracked and has to survive.
    text = ''
      rm -rf .Build/web/ vendor/
      composer update --prefer-dist --no-progress --working-dir="$PROJECT_ROOT"
    '';
  };
  projectValidateComposer = pkgs.writeShellApplication {
    name = "project-validate-composer";
    runtimeInputs = [
      phpEnv
      composer
    ];
    text = ''
      composer validate
    '';
  };
  projectValidateXml = pkgs.writeShellApplication {
    name = "project-validate-xml";
    runtimeInputs = [
      pkgs.libxml2
    ];
    text = ''
      xmllint --schema vendor/phpunit/phpunit/phpunit.xsd --noout phpunit.xml.dist
      # shellcheck disable=SC2046
      xmllint --schema .Build/schemas/xliff-core-1.2-strict.xsd --noout $(find Resources -name '*.xlf')
    '';
  };
  projectLintPhp = pkgs.writeShellApplication {
    name = "project-lint-php";
    runtimeInputs = [
      phpEnv
    ];
    text = ''
      find ./*.php Classes Configuration Tests -name '*.php' -print0 | xargs -0 -n 1 -P 4 php -l
    '';
  };
  projectPhpstan = pkgs.writeShellApplication {
    name = "project-phpstan";
    runtimeInputs = [
      phpEnv
    ];
    text = ''
      ./vendor/bin/phpstan analyse
    '';
  };
  projectTest = pkgs.writeShellApplication {
    name = "project-test";
    runtimeInputs = [
      phpEnv
    ];
    text = ''
      ./vendor/bin/phpunit --testdox
    '';
  };
  # Starts a throw-away MariaDB for the run of the tests.
  projectTestMariadb = pkgs.writeShellApplication {
    name = "project-test-mariadb";
    runtimeInputs = [
      phpEnv
      pkgs.mariadb
    ];
    text = ''
      database_dir=$(mktemp --directory)
      socket="$database_dir/socket"
      trap 'rm -rf "$database_dir"' EXIT

      mariadb-install-db \
        --no-defaults \
        --auth-root-authentication-method=normal \
        --datadir="$database_dir/data" \
        --skip-test-db \
        > "$database_dir/install.log"
      mariadbd \
        --no-defaults \
        --datadir="$database_dir/data" \
        --socket="$socket" \
        --skip-networking \
        > "$database_dir/server.log" 2>&1 &
      server_pid=$!
      trap 'kill "$server_pid"; wait "$server_pid" || true; rm -rf "$database_dir"' EXIT

      until mariadb-admin --no-defaults --socket="$socket" --user=root ping > /dev/null 2>&1; do
        if ! kill -0 "$server_pid" 2> /dev/null; then
          cat "$database_dir/server.log" >&2
          exit 1
        fi
        sleep 0.5
      done

      typo3DatabaseDriver=pdo_mysql \
      typo3DatabaseHost=localhost \
      typo3DatabaseName=typo3 \
      typo3DatabaseUsername=root \
        php -d pdo_mysql.default_socket="$socket" \
        ./vendor/bin/phpunit --testdox --display-all-issues
    '';
  };
  projectCgl = pkgs.writeShellApplication {
    name = "project-cgl";
    runtimeInputs = [
      phpEnv
    ];
    text = ''
    PHP_CS_FIXER_IGNORE_ENV=1 ./vendor/bin/php-cs-fixer fix --dry-run --diff
    '';
  };
  projectCglFix = pkgs.writeShellApplication {
    name = "project-cgl-fix";
    runtimeInputs = [
      phpEnv
    ];
    text = ''
      PHP_CS_FIXER_IGNORE_ENV=1 ./vendor/bin/php-cs-fixer fix --diff
    '';
  };

in pkgs.mkShell {
  name = "TYPO3 Extension Watchlist";
  buildInputs = [
    projectInstall
    projectValidateComposer
    projectValidateXml
    projectLintPhp
    projectPhpstan
    projectCgl
    projectCglFix
    projectTest
    projectTestMariadb
    phpEnv
    composer
    pkgs.yamllint
  ];

  shellHook = ''
    export PROJECT_ROOT="$(pwd)"

    export typo3DatabaseDriver=pdo_sqlite
  '';
}
