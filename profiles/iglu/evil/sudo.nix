{
  security.sudo = {
    enable = true;
    extraRules = [{ groups = [ "wheel" ]; commands = [ "ALL" ]; }];
  };
}
