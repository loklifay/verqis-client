/// Stops the daemon whose pid is in `$dir/<pidFile>` and waits for it to let
/// go of its ports, so that a new one can bind them.
String stopDaemon(String pidFile) =>
    '''
if [ -f "\$dir/$pidFile" ]; then
  kill "\$(cat "\$dir/$pidFile")" 2>/dev/null
  attempt=0
  while [ "\$attempt" -lt 10 ] && kill -0 "\$(cat "\$dir/$pidFile")" 2>/dev/null; do
    attempt=\$((attempt + 1))
    sleep 1
  done
  rm -f "\$dir/$pidFile"
fi''';
