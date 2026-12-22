{
  lib,
  rustPlatform,
  fetchFromGitLab,
  pkg-config,
  dbus,
}:

rustPlatform.buildRustPackage {
  pname = "dmemcg-booster";
  version = "0.1.3";

  src = fetchFromGitLab {
    domain = "gitlab.steamos.cloud";
    owner = "holo";
    repo = "dmemcg-booster";
    rev = "4305d7438ca81a5854fc1f62ead89eedd9fc0f0f";
    hash = "sha256-JDT+JKxgaETinIHiP0Pqb7fPNrvcI6AQu90nmoA/YuI=";
  };

  cargoHash = "sha256-NHK4734Jvi4RJieGn0RjYU0PzQFqaE4exHG77dmukig=";

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ dbus ];

  postInstall = ''
    install -Dm644 dmemcg-booster-system.service $out/lib/systemd/system/dmemcg-booster-system.service
    install -Dm644 dmemcg-booster-user.service $out/lib/systemd/user/dmemcg-booster-user.service
    substituteInPlace $out/lib/systemd/{system,user}/*.service \
      --replace-fail /usr/bin/dmemcg-booster $out/bin/dmemcg-booster
  '';

  meta = {
    description = "Enables and controls dmem cgroup limits to boost foreground games";
    homepage = "https://gitlab.steamos.cloud/holo/dmemcg-booster";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "dmemcg-booster";
  };
}
