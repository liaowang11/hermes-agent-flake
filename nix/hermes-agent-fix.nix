# Keep locked dependencies and the matching source metadata together.
{
  lib,
  makeWrapper,
  runCommand,
  symlinkJoin,
  upstreamPkg,
  sourcePath,
}:
let
  runtimeSource = runCommand "hermes-runtime-source" { } ''
    cp -r ${sourcePath} "$out"
    chmod -R u+w "$out"
    substituteInPlace "$out/pm/workspace.py" \
      --replace-fail '    for entry in source.iterdir():' \
        $'    def copy_writable(source_file, target_file):\n        result = shutil.copy2(source_file, target_file)\n        Path(target_file).chmod(Path(target_file).stat().st_mode | 0o600)\n        return result\n\n    for entry in source.iterdir():' \
      --replace-fail 'shutil.copy2(entry, target)' 'copy_writable(entry, target)' \
      --replace-fail 'shutil.copytree(long_root(entry), long_root(target), ignore=ignore)' \
        $'shutil.copytree(long_root(entry), long_root(target), ignore=ignore, copy_function=copy_writable)\n            for directory, _, _ in os.walk(target):\n                Path(directory).chmod(Path(directory).stat().st_mode | 0o700)'
    # The wrapper supplies the pinned tools. A user PM store under
    # $HERMES_HOME/tools drifts on every source bump, and a Nix rebuild cannot
    # fix it, so an external install keeps PATH activation but drops the warning.
    substituteInPlace "$out/hermes_cli/venv_sync.py" \
      --replace-fail $'    if not problems:\n        return None\n    steward = sealed_steward(Path(project_root))' \
        $'    if not problems or read_install_stamp(project_root).get("updateMechanism") == "external":\n        return None\n    steward = sealed_steward(Path(project_root))'
    # The wake footer's "do not reply to any earlier chat message" clause made
    # gpt-6.1-terra answer every message_agent reply and delivery failure with
    # [SILENT], so Bill never saw the teammate's answer. Keep the provenance
    # prefix (start/suffix matchers rely on the constant), replace the tail.
    substituteInPlace "$out/gateway/run_notifications.py" \
      --replace-fail "Do not treat it as user input, and do not reply to any earlier chat message because of it.]" \
        "It reports the outcome of work you started; it is not a new request. If it carries a result or a teammate's reply the user is waiting for, report that to the user.]"
    # A hosted room publishes only the reply of the member turn it dispatched.
    # A background delegation's wake runs in the member's hidden room session,
    # so its answer never reaches the room. Room turns declare no async
    # delivery, so delegate_task and notify_on_complete run inside the turn.
    substituteInPlace "$out/gateway/run.py" \
      --replace-fail $'        _async_delivery = getattr(_adapter, "supports_async_delivery", True)\n' \
        $'        _async_delivery = getattr(_adapter, "supports_async_delivery", True)\n        if _async_delivery and source.platform == Platform.LOCAL:\n            _local = self._adapter_for_source(source)\n            _policy = (getattr(_local, "policies", None) or {}).get(source.chat_id)\n            if getattr(_policy, "source", None) == "bot_room":\n                _async_delivery = False\n'
    # This tree is the executing project root, so PM reads its stamp from here.
    # Without one it treats the install as unmanaged and replaces the Nix venv
    # on sys.path with its own, dropping packaged extras such as acp.
    cp ${versionedPackage}/share/hermes-agent/install-stamp.json "$out/install-stamp.json"
  '';
  versionedPackage = upstreamPkg.override {
    # Plugin requirements read this release base from the managed install stamp.
    version = "1.0.7";
  };
in
symlinkJoin {
  name = versionedPackage.name;
  paths = [ versionedPackage ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    rm "$out/bin/hermes"
    makeWrapper ${versionedPackage}/bin/hermes "$out/bin/hermes" \
      --prefix PYTHONPATH : ${lib.escapeShellArg (toString runtimeSource)}
  '';
  # PM needs pyproject.toml and uv.lock beside its code. Prepend the exact
  # source tree; appending it loses to the venv's installed package path.
  passthru = versionedPackage.passthru // {
    inherit runtimeSource;
  };
  meta = versionedPackage.meta;
}
