alarm(($ENV{ALARM_SECS} || 300));
exec @ARGV or die "exec failed: $!\n";
