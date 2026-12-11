{ config, inputs, ... }: {
  imports = [
    inputs.home-manager.darwinModules.default

    ./applications
    ./browser.nix
    ./dock.nix
    ./homebrew.nix
    ./system.nix
  ];

  config = {
    home-manager.users.${config.dusk.username} = { lib, ... }: {
      home.activation.createNotesDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        mkdir -p "$HOME/Notes"
      '';
    };

    # crates.io rejects fetchurl's default `curl/X Nixpkgs/Y` User-Agent (403).
    # `fetchurl` lists NIX_CURL_FLAGS in `impureEnvVars`, so anything set on the
    # daemon's launchd env is forwarded into crate fetches. Value is
    # whitespace-split downstream, so the UA must not contain literal spaces.
    launchd.daemons.nix-daemon.serviceConfig.EnvironmentVariables.NIX_CURL_FLAGS =
      "--user-agent=cfcosta-home-nix/1.0+https://github.com/cfcosta/home.nix";

    nix = {
      # Enable building Linux packages using a VM
      linux-builder.enable = true;
      settings.trusted-users = [ "@admin" ];
    };

    # Allow using Touch ID to run `sudo`
    security.pam.services.sudo_local = {
      enable = true;
      touchIdAuth = true;
    };

    users = {
      knownUsers = [ config.dusk.username ];

      users."${config.dusk.username}" = {
        uid = 501;
        shell = config.home-manager.users.${config.dusk.username}.programs.bash.package;
      };
    };
  };
}
