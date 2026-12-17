#!/bin/bash
# usage-log.sh cmd=verify phase=3 outcome=completed result=pass ...   add one line
# usage-log.sh --fields                                              list the fields
# usage-log.sh --quality [SINCE]                                     report per phase
#
# The only way SwiftShip commands write an outcome to the local usage log,
# ~/.claude/swiftship-usage.jsonl (#148). Nothing leaves the Mac. It adds the
# time, the project (folder name) and the SwiftShip version itself, and
# refuses fields or values it doesn't know, so there is no room for free text.
# See templates/_conventions/USAGE-LOG.md.
#
# Adding a line exits 0 when it was written, 2 when it was refused (says why,
# writes nothing). If the log can't be written at all it exits 0 in silence:
# logging never stops a command.
#
# --quality prints one tab-separated line per project and phase, oldest first,
# from verify and review runs since SINCE (a UTC time like
# 2026-12-01T00:00:00Z; default: all). "-" means not recorded. Runs is how
# many times verify ran; the other numbers are from the latest run. Then it
# says how many lines it couldn't read. The log itself is never changed.
set -u
here=$(cd "$(dirname "$0")" && pwd -P)
root=$(cd "$here/../.." && pwd -P); v=$(basename "$root")
case "$v" in
  *[!0-9a-f]*|?|??|???|????|?????|??????) v=$(git -C "$root" rev-parse --short=7 HEAD 2>/dev/null) ;;
esac
UL_VERSION=$(printf '%.7s' "$v") UL_PROJECT=$(basename "$PWD") perl - "$@" <<'PERL'
use strict; use warnings; use JSON::PP; use POSIX 'strftime';
my $log = "$ENV{HOME}/.claude/swiftship-usage.jsonl";
my $int = qr/^\d{1,5}$/; my $of = qr{^(\d{1,5})/(\d{1,5})$};
sub one { my $l = join '|', @_; qr/^(?:$l)$/ }
# name → [pattern, what to write]
my @fields = (
  ['cmd',          one(qw(build review plan autonomous verify bugfix test ship submit)), 'build, review, plan, autonomous, verify, bugfix, test, ship or submit'],
  ['phase',        qr/^\d{1,3}[a-z]?(?:\.\d{1,2})?$/, 'phase number, like 3 or 1b; leave out if there is none'],
  ['outcome',      one(qw(completed blocked partial cancelled)), 'how the run ended: completed, blocked, partial or cancelled'],
  ['result',       one(qw(pass partial fail)), 'verify only: pass, partial or fail'],
  ['blocked_on',   one(qw(manual-task critical-finding build-failure verify-failure other)), 'only with outcome=blocked: manual-task, critical-finding, build-failure, verify-failure or other'],
  ['model',        qr/^[a-z]+(?:-[a-z0-9]+)*$/, 'model the command ran on, like sonnet-5-5'],
  ['tasks',        $of, 'build, autonomous: done/total, like 4/6'],
  ['degraded',     one('no-agents'), 'no-agents'],
  ['agent.NAME',   $int, 'how many agents of that name ran, like agent.swiftui-builder=2 or agent.swift-generalist:opus=1'],
  ['criteria',     $of, 'verify: criteria proven/total'],
  ['planted',      $of, 'verify: planted bugs caught/planted'],
  ['flows',        $of, 'verify: flows passed/recorded'],
  ['unused',       $int, 'verify, review: new code nothing uses'],
  ['weakened',     $int, 'verify, review: weakened tests without a reason'],
  (map { [$_, $int, "verify, review: number of $_ issues"] } qw(critical high medium low)),
  ['refuted',      $int, 'review: findings thrown out after a second check'],
);
my %field = map { $_->[0] => $_ } @fields;
my %only = (result => [qw(verify)], tasks => [qw(build autonomous)], refuted => [qw(review)],
  (map { $_ => ['verify'] } qw(criteria planted flows)), (map { $_ => [qw(verify review)] } qw(unused weakened critical high medium low)));
sub refuse { print STDERR "usage-log: $_[0]\nNothing was written. Fields: usage-log.sh --fields\n"; exit 2 }

refuse('no fields given') unless @ARGV;
if ($ARGV[0] eq '--fields') { printf "%-12s %s\n", $_->[0], $_->[2] for @fields; exit 0 }

if ($ARGV[0] eq '--quality') {
  my $since = $ARGV[1] // '';
  open my $h, '<', $log or do { print "No usage log yet.\n"; exit 0 };
  my (%p, $bad, $old); $bad = $old = 0;
  while (my $line = <$h>) {
    next unless $line =~ /\S/;
    my $j = eval { JSON::PP->new->utf8->decode($line) };
    if (ref $j ne 'HASH' || !defined $j->{event} || ref $j->{cmd} || ref $j->{phase} || !defined $j->{cmd} || !defined $j->{project} || !defined $j->{ts}) { $bad++; next }
    next if $j->{event} ne 'outcome' || $j->{cmd} !~ /^(verify|review)$/ || $j->{ts} lt $since || !defined $j->{phase};
    $old++ if !defined $j->{version};
    my $r = $p{"$j->{project}\t$j->{phase}"} //= { first => $j->{ts}, runs => 0 };
    my $q = ref $j->{quality} eq 'HASH' ? $j->{quality} : {};
    my $f = ref $j->{findings} eq 'HASH' ? $j->{findings} : {};
    if ($j->{cmd} eq 'verify') {
      $r->{runs}++; my $res = defined $j->{result} && !ref $j->{result} ? $j->{result} : '-';
      $r->{one} //= $res; $r->{last} = $res; $r->{version} = $j->{version};
      $r->{$_} = defined $q->{"${_}_total"} ? ($q->{$_} // 0) . '/' . $q->{"${_}_total"} : '-' for qw(criteria planted flows);
      $r->{unused} = $q->{unused}; $r->{weakened} = $q->{weakened};
    } else {
      $r->{review} = join '/', map { $f->{$_} // 0 } qw(critical high medium) if %$f;
      $r->{version} //= $j->{version};
    }
  }
  print join("\t", qw(project phase date version runs first last criteria planted flows unused weakened review(c/h/m))), "\n";
  for (sort { $p{$a}{first} cmp $p{$b}{first} || $a cmp $b } keys %p) {
    my $r = $p{$_};
    print join("\t", $_, substr($r->{first}, 0, 10), $r->{version} // '-', $r->{runs}, map { $_ // '-' } @$r{qw(one last criteria planted flows unused weakened review)}), "\n";
  }
  print "$old of these runs were logged before quality numbers existed.\n" if $old;
  print "$bad lines couldn't be read and were skipped.\n" if $bad;
  exit 0;
}

my (%v, %agents);
for (@ARGV) {
  /^([^=]+)=(.*)$/s or refuse("'$_' isn't name=value");
  my ($n, $x) = ($1, $2);
  if ($n eq 'model') { $x =~ s/^claude-//; $x =~ tr/./-/ }
  if ($n =~ /^agent\./) {
    $n =~ /^agent\.([A-Za-z][A-Za-z-]{1,40}(?::(?:opus|sonnet|haiku|fable))?)$/ or refuse("'$n': write agent.NAME or agent.NAME:opus");
    my $a = $1; $x =~ $int or refuse("$n=$x: expected a number"); $agents{$a} = $x + 0; next;
  }
  my $f = $field{$n}; refuse("unknown field '$n'") if !$f || $n eq 'agent.NAME';
  refuse("'$n' is given twice") if exists $v{$n};
  $x =~ $f->[1] or refuse("$n=$x: expected $f->[2]");
  if ($f->[1] eq $of) { my ($a, $b) = $x =~ $of; refuse("$n=$x: the first number can't be larger") if $a > $b }
  $v{$n} = $x;
}
defined $v{$_} or refuse("'$_' is missing") for qw(cmd outcome);
for my $n (grep { $only{$_} } sort keys %v) { refuse("'$n' doesn't belong to cmd=$v{cmd}") unless grep { $_ eq $v{cmd} } @{ $only{$n} } }
refuse('outcome=blocked needs blocked_on') if $v{outcome} eq 'blocked' && !defined $v{blocked_on};
refuse('blocked_on needs outcome=blocked') if $v{outcome} ne 'blocked' && defined $v{blocked_on};
refuse('verify needs a result: pass, partial or fail') if $v{cmd} eq 'verify' && $v{outcome} eq 'completed' && !defined $v{result};

my (%o, %q, %f);
$o{$_} = $v{$_} for grep { defined $v{$_} } qw(cmd outcome result blocked_on model degraded);
$o{phase} = $v{phase} =~ /^\d+$/ ? $v{phase} + 0 : $v{phase} if defined $v{phase};
@o{qw(tasks_done tasks_total)} = map { $_ + 0 } $v{tasks} =~ $of if defined $v{tasks};
for (qw(criteria planted flows)) { @q{$_, "${_}_total"} = map { $_ + 0 } $v{$_} =~ $of if defined $v{$_} }
for (qw(unused weakened)) { $q{$_} = $v{$_} + 0 if defined $v{$_} }
for (qw(critical high medium low refuted)) { $f{$_} = $v{$_} + 0 if defined $v{$_} }
$o{agents} = \%agents if %agents; $o{quality} = \%q if %q; $o{findings} = \%f if %f;
$o{ts} = strftime('%Y-%m-%dT%H:%M:%SZ', gmtime); $o{event} = 'outcome'; $o{project} = $ENV{UL_PROJECT};
$o{version} = $ENV{UL_VERSION} if ($ENV{UL_VERSION} // '') ne '';
mkdir "$ENV{HOME}/.claude" unless -d "$ENV{HOME}/.claude";
{ no warnings; open my $h, '>>', $log or exit 0; print $h JSON::PP->new->canonical->encode(\%o) . "\n"; close $h }
exit 0;
PERL
