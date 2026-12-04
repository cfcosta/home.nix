{ config, pkgs, ... }:
{
  imports = [
    ./codex-desktop.nix
  ];

  config = {
    environment.systemPackages = with pkgs; [
      antigravity-cli
      claude-code
      codex
      duskpi
      heiko
    ];

    home-manager.users.${config.dusk.username} = _: {
      home.file = {
        ".pi/agent/settings.json".text = builtins.toJSON {
          defaultProvider = "openai-codex";
          defaultModel = "gpt-5.6-sol";
          defaultThinkingLevel = "xhigh";
        };

        ".claude/skills" = {
          source = "${pkgs.duskpi.out}/skills";
          recursive = true;
        };

        ".agents/skills" = {
          source = "${pkgs.duskpi.out}/skills";
          recursive = true;
        };
      };
    };
  };
}
