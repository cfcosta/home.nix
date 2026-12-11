{ pkgs, ... }: {
  config = {
    environment.systemPackages = with pkgs; [ mas ];

    homebrew = {
      enable = true;

      brews = [ "nss" ];
      casks = [
        "balenaetcher"
        "betaflight-configurator"
        "bitwarden"
        "brave-browser"
        "chatgpt"
        "claude"
        "discord"
        "handbrake-app"
        "inkscape"
        "linearmouse"
        "microsoft-teams"
        "moonlight"
        "mountain-duck"
        "mullvad-vpn"
        "obs"
        "obsidian"
        "orbstack"
        "psysonic"
        "rex-app"
        "secretive"
        "slack"
        "steam"
        "syncthing-app"
        "tailscale-app"
        "todoist-app"
        "vlc"
        "whatsapp"
      ];

      caskArgs.no_quarantine = true;

      onActivation = {
        autoUpdate = true;
        upgrade = true;
        cleanup = "uninstall";
      };
    };
  };
}
