{
  # Whether `services`, from config.systemd, gives this unit something to run. Setting any option of
  # a unit, such as `onFailure`, creates it, so its existence alone proves nothing.
  isDefined =
    services: unit:
    services ? ${unit} && (services.${unit}.serviceConfig ? ExecStart || services.${unit}.script != "");
}
