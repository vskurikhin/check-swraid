# check-swraid
Nagios plugin for monitoring Linux software RAID via SNMP v2c and SWRAID-MIB.

Native Perl SNMP check
----------------------

On Debian install libsnmp-perl for the SNMP.pm bindings to Net-SNMP.

    apt install libsnmp-perl
    install -m 0755 check_swraid_libsnmp.pl /usr/local/lib/nagios/plugins/
    /usr/local/lib/nagios/plugins/check_swraid_libsnmp.pl -H 192.0.2.10 -C public -t 10 -d

Use the installed path in command_line and omit -d for normal checks.
The native Perl check reports WARNING for active RAID1 arrays with fewer
than two reported members or an unknown member count. Faulty arrays still
take precedence. The MIB does not report configured size, so this check
cannot distinguish a healthy two-way mirror from two remaining members
of a three-way mirror.
Run "prove t/check_swraid_libsnmp.t" for offline tests with a mock SNMP.pm.

The table and both scalars share a 60-second cache. The agent loads mdstat
before the table iterator selects a row, including on the first GETNEXT
after startup or cache expiry. For older agents the Perl check still
retries an empty walk once within the original timeout.

For a cold-cache integration test, run "sh t/integration/run.sh" in a
disposable Ubuntu 26.04 container with gcc (or tcc), libc6-dev, libsnmp-dev,
libsnmp-perl, snmp and snmpd. It builds a temporary module using a test
mdstat file and a three-second cache. It sends a single GETNEXT to the
loopback agent before running the Nagios check, then verifies cache expiry.

The integration test expects the agent sources in `../snmp-swraid` relative
to the plugin repository. To use another checkout, run

    SNMP_SWRAID_DIR=/path/to/snmp-swraid sh t/integration/run.sh
