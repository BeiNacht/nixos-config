{
  config,
  pkgs,
  ...
}: {
  environment.systemPackages = with pkgs; [
    # insomnia # rest tool # temp deactivated
    meld # diff tool
    dbeaver-bin # db viewer

    # rust
    cargo
    nodejs
    pnpm

    codegraph # pre-indexed code knowledge graph for AI coding agents

    claude-monitor

    harlequin # tui sql client
    python313
  ];

  # programs = {
  #   adb.enable = true;
  # };
}
