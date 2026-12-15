use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use FindBin;
use IPC::Open3;
use Symbol qw(gensym);

my $dir = tempdir(CLEANUP => 1);
open my $mock, '>', "$dir/SNMP.pm" or die $!;
print $mock <<'MOCK';
package SNMP::Varbind;
sub new { bless $_[1], $_[0] }
package SNMP::Session;
my $root = '.1.3.6.1.4.1.2021.13.18.1.1';
sub new {
    my ($class, %args) = @_;
    die unless $args{Version} == 2 && $args{Timeout} == 1_000_000 &&
        $args{UseNumeric} && !$args{UseEnums} && $args{Community} eq 'secret.42';
    return bless { rows => [split /,/, $ENV{TABLE}], cursor => $root }, $class;
}
sub getnext {
    my ($self, $var) = @_;
    die unless $var->[0] eq $self->{cursor};
    my $next = shift @{$self->{rows}} // 'end';
    if ($next eq 'timeout') {
        $self->{ErrorNum} = -24;
        $self->{ErrorStr} = 'Timeout';
        return;
    }
    if ($next eq 'end') {
        @$var = ('.1.3.6.1.4.1.2021.13.18.100', '0', 0, 'INTEGER');
        $self->{cursor} = "$root.1";
        return 0;
    }
    if ($next eq 'eom') {
        $var->[3] = 'ENDOFMIBVIEW';
        return 'ENDOFMIBVIEW';
    }
    my ($col, $index, $value) = split /:/, $next;
    my ($tag, $iid) = ("$root.$col", $index);
    ($tag, $iid) = ("$tag.$index", '') if $col == 6;
    $self->{cursor} = $tag;
    @$var = ($tag, $iid, $value, $col == 2 ? 'OCTETSTR' : 'INTEGER');
    return $value;
}
1;
MOCK
close $mock or die $!;

sub check {
    my ($case, $table, $code, $pattern, @options) = @_;
    local $ENV{TABLE} = $table;
    my $err = gensym;
    my $pid = open3(undef, my $out, $err, $^X, "-I$dir",
        "$FindBin::Bin/../check_swraid_libsnmp.pl", '-H', 'localhost',
        '-C', 'secret.42', '-t', 1, @options);
    my $result = join '', <$out>;
    my $log = join '', <$err>;
    waitpid $pid, 0;
    is($?, $code << 8, "$case exit");
    like($result, $pattern, "$case output");
    if (@options) {
        like($log, qr/GETNEXT.*index=1 name=md1 state=active.*result=OK/s, 'debug');
        unlike($log, qr/secret\.42/, 'community hidden');
    } else {
        is($log, '', "$case quiet");
    }
}
my $names = '1:1:1,1:2:2,2:1:md1,2:2:md0';
check('first walk skipped', "end,$names,6:1:2,6:2:2", 0, qr/^SWRAID OK - md1=active, md0=active$/);
check('active', "$names,3:1:raid1,3:2:raid1,4:1:secret.42,5:1:2,5:2:2,6:1:2,6:2:2",
      0, qr/^SWRAID OK - md1=active, md0=active$/, '-d');
my $mirrors = '2:1:md0,2:2:md1,3:1:raid1,3:2:raid1,4:1:nvme1n1p2[1],4:2:nvme1n1p4[2]';
check('two incomplete mirrors', "$mirrors,5:1:1,5:2:1,6:1:2,6:2:2", 1,
      qr/^SWRAID WARNING - md0=degraded \(RAID1, members=1\), md1=degraded \(RAID1, members=1\)$/);
check('one incomplete mirror', "$mirrors,5:1:2,5:2:1,6:1:2,6:2:2", 1,
      qr/WARNING - md0=active, md1=degraded/);
check('faulty wins over degraded', "$mirrors,5:1:2,5:2:1,6:1:3,6:2:2", 2,
      qr/CRITICAL - md0=faulty, md1=degraded/);
check('missing count', '2:1:md0,3:1:raid1,6:1:2', 1, qr/WARNING .*count unknown/);
for my $count (0..3) {
    my $warning = $count < 2;
    check("RAID1 members=$count", "2:1:md0,3:1:raid1,5:1:$count,6:1:2",
          $warning ? 1 : 0, $warning ? qr/WARNING .*members=$count/ : qr/OK - md0=active$/);
}
check('threshold only for RAID1', '2:1:md0,3:1:linear,5:1:1,6:1:2', 0, qr/OK - md0=active$/);
check('faulty single member', '2:1:md0,3:1:raid1,5:1:1,6:1:3', 2, qr/CRITICAL - md0=faulty$/);
check('inactive', "$names,6:1:2,6:2:1,eom", 1, qr/WARNING .*md0=inactive/);
check('faulty', "$names,6:1:3,6:2:1", 2, qr/CRITICAL .*md1=faulty, md0=inactive/);
check('missing', "$names,6:1:2", 1, qr/WARNING .*md0=unknown/);
check('empty', '', 1, qr/WARNING .*empty/);
check('timeout', 'timeout', 1, qr/WARNING .*timeout/);
check('partial', "$names,6:1:3,timeout", 2, qr/CRITICAL .*timeout.*md1=faulty/);
check('loop', "$names,6:1:2,6:2:2,6:2:2", 1, qr/WARNING .*failed/);
check('zero index', '2:0:md0,6:0:2', 0, qr/OK - md0=active/);
done_testing;
