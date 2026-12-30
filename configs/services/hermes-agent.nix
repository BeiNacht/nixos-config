{
  config,
  inputs,
  ...
}: {
  imports = [inputs.hermes-agent.nixosModules.default];

  # KEY=value lines for the gateway, e.g.:
  #   TELEGRAM_BOT_TOKEN=...
  #   TELEGRAM_ALLOWED_USERS=<your numeric telegram user id>
  sops.secrets.hermes-env = {
    owner = config.services.hermes-agent.user;
    group = config.services.hermes-agent.group;
    mode = "0440";
  };

  environment.persistence."/persist".directories = [
    "/var/lib/hermes"
  ];

  services.hermes-agent = {
    enable = true;
    # `hermes` CLI on PATH with HERMES_HOME pointing at the service state,
    # so `hermes setup --portal` / `hermes chat` share state with the gateway.
    addToSystemPackages = true;
    environmentFiles = [config.sops.secrets.hermes-env.path];
    settings.model = {
      # Claude subscription via OAuth: run `hermes auth add anthropic --type oauth`
      # once as alex on vps-arm (or put ANTHROPIC_TOKEN from `claude setup-token`
      # into the hermes-env sops secret).
      provider = "anthropic";
      default = "claude-sonnet-4-6";
    };
  };

  # Let alex use the CLI against the service's state dir (2770, group hermes).
  users.users.alex.extraGroups = [config.services.hermes-agent.group];
}
