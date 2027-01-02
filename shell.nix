{
  pkgs ? import <nixpkgs> { },
  phpVersionString ? "php86",
}:

let
  php = pkgs.${phpVersionString}.buildEnv {
    extraConfig = ''
      memory_limit = 4G
    '';
  };

  inherit(php.packages) composer;

  projectInstall = pkgs.writeShellApplication {
    name = "project-install";
    runtimeInputs = [
      php
      composer
    ];
    # .Build/schemas/ is tracked and has to survive.
    text = ''
      rm -rf .Build/web/ vendor/
      composer update --prefer-dist --no-progress
    '';
  };
  projectValidateComposer = pkgs.writeShellApplication {
    name = "project-validate-composer";
    runtimeInputs = [
      php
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
      php
      pkgs.git
    ];
    text = ''
      git ls-files -z '*.php' | xargs -0 -n 1 -P 4 php -l
    '';
  };
  projectPhpstan = pkgs.writeShellApplication {
    name = "project-phpstan";
    runtimeInputs = [
      php
    ];
    text = ''
      ./vendor/bin/phpstan analyse
    '';
  };
  projectCheckDependencies = pkgs.writeShellApplication {
    name = "project-check-dependencies";
    runtimeInputs = [
      php
    ];
    text = ''
      ./vendor/bin/composer-dependency-analyser
    '';
  };
  projectTest = pkgs.writeShellApplication {
    name = "project-test";
    runtimeInputs = [
      php
    ];
    text = ''
      ./vendor/bin/phpunit --testdox
    '';
  };
  # Starts a throw-away MariaDB for the run of the tests.
  projectTestMariadb = pkgs.writeShellApplication {
    name = "project-test-mariadb";
    runtimeInputs = [
      php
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
      php
    ];
    text = ''
    PHP_CS_FIXER_IGNORE_ENV=1 ./vendor/bin/php-cs-fixer fix --dry-run --diff
    '';
  };
  projectCglFix = pkgs.writeShellApplication {
    name = "project-cgl-fix";
    runtimeInputs = [
      php
    ];
    text = ''
      PHP_CS_FIXER_IGNORE_ENV=1 ./vendor/bin/php-cs-fixer fix --diff
    '';
  };

in pkgs.mkShellNoCC {
  name = "TYPO3 Extension Watchlist";
  buildInputs = [
    projectInstall
    projectValidateComposer
    projectValidateXml
    projectLintPhp
    projectPhpstan
    projectCheckDependencies
    projectCgl
    projectCglFix
    projectTest
    projectTestMariadb
    php
    composer
    pkgs.yamllint
  ];

  typo3DatabaseDriver = "pdo_sqlite";
}
