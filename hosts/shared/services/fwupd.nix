{...}: {
  services.fwupd.enable = true;

  # fwupd-refresh.service carries only `After=network-online.target`, so nothing
  # orders it against polkit. Its daily timer can therefore fire inside the
  # window where a nixos-rebuild has polkit stopped for a restart, and fwupdmgr
  # then downloads the whole metadata set and dies on "PolicyKit daemon is not
  # available" (exit 1). Observed on epsilon 2026-12-07 at 23:43:46-48 - a
  # two-second window.
  #
  # The cost is out of all proportion to a refresh being skipped:
  # switch-to-configuration returns 4 for "some units failed", nh treats that as
  # fatal and aborts after the test activation, so the new system is live but
  # was never registered as a generation - /run/current-system pointed at the
  # new build while /nix/var/nix/profiles/system still pointed at the old one,
  # and a reboot would have silently reverted it.
  #
  # `wants` is the half that does the work: it pulls polkit into fwupd-refresh's
  # own transaction, so a stopped polkit is started rather than merely ordered
  # against. `after` then puts it first. Both are needed - polkit.service is a
  # plain unit here (Type=notify-reload, no socket and no systemd D-Bus
  # activation, TriggeredBy empty), so nothing else would bring it back in time.
  systemd.services.fwupd-refresh = {
    after = ["polkit.service"];
    wants = ["polkit.service"];
  };
}
