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
      # Needs OPENROUTER_API_KEY=... in the hermes-env sops secret.
      # List usable free models with scripts/openrouter-free-models.py.
      provider = "openrouter";
      default = "google/gemma-4-31b-it:free";
    };
  };

  # Don't add alex to the hermes group. The module keeps HERMES_HOME at 2770,
  # and the gateway refuses a group-writable home unless the group is private
  # to the hermes user (unsafe_control_permissions). Use the CLI as the service
  # user instead: `sudo -u hermes hermes chat`.
}
