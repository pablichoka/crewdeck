use POSIX qw(setsid);
setsid() or die "setsid: $!";
alarm(60);
exec @ARGV or die "exec: $!";
