#!/usr/bin/perl
use strict;
use warnings;
use Getopt::Long qw(GetOptions);

my ($host, $community, $help, $debug);
my $timeout = 10;
my $usage = "Usage: check_swraid_libsnmp.pl -H HOST -C COMMUNITY [-t SECONDS] [-d] (SNMP v2c)\n";
Getopt::Long::Configure('no_ignore_case');
GetOptions('H|host=s' => \$host, 'C|community=s' => \$community,
           't|timeout=i' => \$timeout, 'd|debug' => \$debug, 'h|help' => \$help)
    or do { print "UNKNOWN - $usage"; exit 3 };
if ($help) { print $usage, "  -d, --debug  Show SNMP responses and RAID details on stderr\n"; exit 0 }
if (@ARGV || !defined($host) || $host !~ /\A[^-\s]\S*\z/ ||
    !length($community // '') || $timeout < 1) {
    print "UNKNOWN - $usage";
    exit 3;
}

sub debug_log {
    return unless $debug;
    my ($message) = @_;
    $message =~ s/\Q$community\E/[redacted]/g;
    $message =~ s/[\x00-\x1f\x7f]/?/g;
    print STDERR "DEBUG: $message\n";
}

my $entry = '.1.3.6.1.4.1.2021.13.18.1.1';
my @states = ('unknown', 'inactive', 'active', 'faulty');
my (%rows, @errors);

# Load at runtime so Nagios gets a single status line even without libsnmp-perl.
unless (eval { require SNMP; 1 }) {
    debug_log($@);
    print "SWRAID WARNING - Cannot load SNMP.pm (libsnmp-perl)\n";
    exit 1;
}

sub walk_table {
    debug_log("libsnmp GETNEXT v2c host=$host timeout=$timeout seconds oid=$entry");
    my $session = SNMP::Session->new(
        DestHost => $host, Community => $community, Version => 2,
        Timeout => $timeout * 1_000_000, Retries => 0,
        UseNumeric => 1, UseLongNames => 1, UseEnums => 0, UseSprintValue => 0,
    ) or die "Cannot open SNMP session\n";

    # A cold agent may skip the entire table on the first GETNEXT.
    # Retry only an empty walk, within the original timeout.
    for my $start ($entry, "$entry.1") {
        debug_log("Starting GETNEXT at $start");
        walk_from($session, $start);
        last if %rows;
    }
}

sub walk_from {
    my ($session, $start) = @_;
    my $var = SNMP::Varbind->new([$start]);
    my ($last_column, $last_index) = (0, 0);
    while (1) {
        my $value = $session->getnext($var);
        if ($session->{ErrorNum} || $session->{ErrorStr}) {
            die(($session->{ErrorStr} || 'SNMP request failed') . "\n");
        }
        my ($tag, $iid, undef, $type) = @$var;
        debug_log(sprintf "GETNEXT tag='%s' iid='%s' type='%s'",
                  map { $_ // '<undef>' } ($tag, $iid, $type)) if $debug;
        last if ($type // '') eq 'ENDOFMIBVIEW';
        die "No SNMP response\n" unless defined $tag && defined $value;
        last if $value eq 'ENDOFMIBVIEW' && ($type // '') ne 'OCTETSTR';
        die "RAID table unavailable\n" if ($type // '') =~ /^NOSUCH(?:OBJECT|INSTANCE)$/;

        # Without SWRAID-MIB the instance may be part of the numeric tag.
        my $oid = $tag =~ /^\./ ? $tag : ".$tag";
        $oid .= ".$iid" if defined $iid && length $iid;
        die "Unexpected SNMP OID\n" unless $oid =~ /^\.\d+(?:\.\d+)*$/;
        unless ($oid =~ /^\Q$entry\E\./) {
            debug_log("End of RAID table: $oid outside $entry");
            last;
        }
        debug_log("SNMP: $oid = $value");
        unless ($oid =~ /^\Q$entry\E\.([1-6])\.(\d+)$/) {
            die "Unexpected RAID table OID\n";
        }
        my ($column, $index) = ($1, $2);
        die "Non-increasing SNMP OID\n" if $column < $last_column ||
            ($column == $last_column && $index <= $last_index);
        ($last_column, $last_index) = ($column, $index);

        my $row = $rows{$index} //= {};
        if ($column == 2 && $value =~ /\A[^|\x00-\x1f\x7f]+\z/) {
            $row->{name} = $value;
        }
        $row->{level} = lc $value if $column == 3;
        $row->{units} = $value if $column == 5 && $value =~ /\A[0-9]+\z/;
        if ($column == 6 && $value =~ /\A[123]\z/) {
            $row->{state} = $states[$value];
        }
    }
}

{
    local $SIG{ALRM} = sub { die "SNMP timeout\n" };
    eval {
        alarm $timeout;
        walk_table();
        alarm 0;
    };
    alarm 0;
    if (my $error = $@) {
        debug_log($error);
        push @errors, $error =~ /time(?:d out|out)/i ? 'SNMP timeout' : 'SNMP walk failed';
    }
}
push @errors, 'empty RAID table' unless %rows || @errors;
debug_log($_) for @errors;

my $code = @errors ? 1 : 0;
my @devices;
for my $index (sort { $a <=> $b } keys %rows) {
    my $row = $rows{$index};
    my $name = $row->{name} // "index[$index]";
    my $state = $row->{state} // 'unknown';
    my $display = $state;
    my $warning = $state ne 'active' || !defined $row->{name};
    # swRaidUnitCount reports present members, not the configured array size.
    if ($state eq 'active' && ($row->{level} // '') eq 'raid1') {
        if (!defined $row->{units}) {
            $warning = 1;
            $display = 'active (RAID1 member count unknown)';
        } elsif ($row->{units} < 2) {
            $warning = 1;
            $display = "degraded (RAID1, members=$row->{units})";
        }
    }
    debug_log("index=$index name=$name state=$display");
    push @devices, "$name=$display";
    $code = 2 if $state eq 'faulty';
    $code = 1 if !$code && $warning;
}

my @labels = qw(OK WARNING CRITICAL);
debug_log("result=$labels[$code] exit=$code");
print "SWRAID $labels[$code] - ", join(', ', @errors, @devices), "\n";
exit $code;
