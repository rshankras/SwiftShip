#!/bin/bash
# never-wired.sh BASE     check declarations added since the commit BASE
# never-wired.sh --all    check every declaration in the project
#
# Finds code that exists, compiles and may even have a test, but that nothing
# in the app uses (#128). Used by /apple:verify and /apple:review. Run from the
# project root. BASE is compared with the working tree, new files included.
#
# Looks at types, functions and properties at file or type level. A use is the
# name appearing in shipping Swift code (or an Info.plist) outside its own
# body. Comments, plain string text, #Preview blocks, PreviewProviders and test
# folders aren't uses; neither is code that is itself unused.
#
# Prints, tab-separated:
#   NOT-WIRED  kind name  file:line  only tests | only previews | nothing uses it
#   MAYBE      kind name  file:line  why (its type adopts a protocol from a
#              framework or package, which may be what calls it)
# then one total line. Exits 0 when nothing is NOT-WIRED, 1 when something is,
# 2 when it couldn't run.
#
# It matches by name, so it errs towards silence: two functions with the same
# name count as used when either is. Left out: overrides, @main, @objc and
# @IBAction code, public API of a Swift package, protocol requirements, Codable
# and @Model properties, preview helpers, and types the system finds itself (App Intents, …).
set -u
[ $# -eq 1 ] || { echo "usage: never-wired.sh BASE | --all" >&2; exit 2; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "never-wired: not inside a git repository" >&2; exit 2; }
if [ "$1" != --all ]; then
  git rev-parse -q --verify "$1^{commit}" >/dev/null || { echo "never-wired: no such commit: $1" >&2; exit 2; }
fi
NW_BASE="$1" perl - <<'PERL'
use strict; use warnings;
my $base = $ENV{NW_BASE}; my $all = $base eq '--all';

sub lines_of { open(my $p, '-|', 'git', '-c', 'core.quotepath=off', @_) or exit 2; local $/ = "\n"; my @l = <$p>; close $p; chomp @l; @l }
my @files = grep { -f && !m{(^|/)(Pods|\.build|DerivedData|Generated|build|Carthage)/} }
  do { my %s; grep { !$s{$_}++ } lines_of('ls-files', '--cached', '--others', '--exclude-standard', '--', '*.swift') };
my $istest = qr{(^|/)[^/]*Tests?/|Tests?\.swift$};

# --- What was added -------------------------------------------------------------
my (%added, %gone);
unless ($all) {
  my $f = '';
  for (lines_of('diff', '-U0', '--no-color', '--no-ext-diff', '--no-renames', '--relative', $base, '--', '*.swift')) {
    if (m{^\+\+\+ (?:b/)?(.*?)\t?$}) { $f = $1 }
    elsif (/^--- /) { }
    elsif (/^@@ -\S+ \+(\d+)(?:,(\d+))? @@/) { my $n = $2 // 1; $added{$f}{$_} = 1 for $1 .. $1 + $n - 1 }
    # A name that was declared before was edited or moved, not added.
    elsif (/^-.*?\b(?:func|struct|class|enum|actor|protocol|var|let)\s+`?(\w+)/) { $gone{$1} = 1 }
  }
  $added{$_}{all} = 1 for lines_of('ls-files', '--others', '--exclude-standard', '--', '*.swift');
}

# --- Read the code: tokens with line numbers, no comments or string text --------
sub tokens {
  my ($s) = @_; my @t; my $ln = 1; my @interp;   # @interp: open \( ... ) inside strings
  pos($s) = 0;
  my $string = sub {   # after an opening quote; returns at its end or at \(
    my ($q, $h) = @_;
    while (pos($s) < length $s) {
      if ($s =~ /\G\\\Q$h\E\(/gc) { push @interp, [1, $q, $h]; return }
      if ($s =~ /\G\Q$q$h\E/gc) { return }
      if ($h eq '' && $s =~ /\G\\./gcs) { next }
      $s =~ /\G(.)/gcs; $ln++ if $1 eq "\n";
      return if $1 eq "\n" && length($q) == 1;
    }
  };
  while (pos($s) < length $s) {
    if ($s =~ /\G\n/gc) { $ln++ }
    elsif ($s =~ /\G[ \t\r]+/gc) { }
    elsif ($s =~ m{\G//[^\n]*}gc) { }
    elsif ($s =~ m{\G/\*}gc) {
      my $d = 1;
      while ($d && $s =~ m{\G.*?(/\*|\*/|\n|\z)}gcs) { if ($1 eq '/*') { $d++ } elsif ($1 eq '*/') { $d-- } elsif ($1 eq '') { last } else { $ln++ } }
    }
    elsif ($s =~ /\G(#*)("""|")/gc) { $string->($2, $1) }
    elsif ($s =~ /\G(?:`(\w+)`|([@#\$]?[A-Za-z_]\w*))/gc) { push @t, [defined $1 ? "`$1" : $2, $ln] }
    elsif ($s =~ /\G(->|\$[0-9]+|[0-9]\w*(?:\.[0-9]\w*)?)/gc) { push @t, [$1, $ln] }   # $0.name is a use of name
    else {
      $s =~ /\G(.)/gcs; my $c = $1;
      if (@interp) {
        $interp[-1][0]++ if $c eq '(';
        if ($c eq ')' && --$interp[-1][0] == 0) { my $i = pop @interp; $string->($i->[1], $i->[2]); next }
      }
      push @t, [$c, $ln];
    }
  }
  return \@t;
}
sub plain { my $x = shift; $x =~ s/^[`\$]//; $x }

my (@decl, %uses, %testuse, %pvuse, %adopts, %needs, %extbody, %isproto, %pkg);
sub in_package { my $d = shift; while ($d =~ s{/?[^/]*$}{}) { return 1 if $pkg{$d} //= (-f ($d eq '' ? 'Package.swift' : "$d/Package.swift")) ? 1 : 0; last if $d eq '' } 0 }

for my $f (@files) {
  open my $h, '<', $f or next; local $/; my $t = tokens(scalar <$h>); close $h;
  if ($f =~ $istest) { $testuse{plain($_->[0])} = 1 for @$t; next }
  my $package = in_package($f);
  my $firstdecl = @decl;
  my (@scope, %skip, @mods, @preview); my $n = @$t; my $round = 0;
  my $type = sub { !@scope || $scope[-1]{type} };
  my $open;   # what the next { belongs to
  for (my $i = 0; $i < $n; $i++) {
    my $w = $t->[$i][0];
    if ($w eq '(' || $w eq '[') { $round++; next }
    if ($w eq ')' || $w eq ']') { $round-- if $round; next }
    if ($w eq '{') {
      push @scope, { %{ $open && $open->{round} == $round ? $open : {} }, from => $i, outer => $round };
      undef $open if $open && $open->{round} == $round; $round = 0; @mods = (); next
    }
    if ($w eq '}') {
      my $s = pop @scope or next; $round = $s->{outer}; @mods = ();
      $s->{decl}{to} = $i if $s->{decl};
      push @{ $extbody{$s->{ext}} }, [$f, $s->{from}, $i] if $s->{ext};
      push @preview, [$s->{from}, $i] if $s->{preview};
      next
    }
    if ($w eq '#Preview') { $open = { preview => 1, round => $round }; next }
    next if $round;
    my $prev = $i ? $t->[$i-1][0] : ''; my $next = $i + 1 < $n ? $t->[$i+1][0] : '';
    if ($w =~ /^(struct|class|enum|actor|protocol|extension)$/ && $prev ne 'import' && $prev ne '.' && $next =~ /^`?[A-Za-z_]\w*$/
        && $next !~ /^(func|var|let|subscript|override|final)$/) {
      my $j = $i + 1; my $name = plain($next); my $first = $j;
      if ($w eq 'extension') { while ($j + 2 < $n && $t->[$j+1][0] eq '.') { $j += 2; $name = plain($t->[$j][0]) } }
      $skip{$_} = 1 for $first .. $j;
      my ($angle, @p) = (0); my $colon = 0; my $k = $j + 1;
      for (; $k < $n && $t->[$k][0] ne '{'; $k++) {
        my $x = $t->[$k][0];
        if ($x eq '<') { $angle++ } elsif ($x eq '>') { $angle-- }
        elsif ($angle) { } elsif ($x eq ':') { $colon = 1 } elsif ($x eq 'where') { $colon = 0 }
        elsif ($colon && $x =~ /^[A-Z]\w*$/ && ($k + 1 >= $n || $t->[$k+1][0] ne '.')) { push @p, $x }
      }
      $adopts{$name}{$_} = 1 for @p;
      $adopts{$name}{'@Model'} = 1 if grep { $_ eq '@Model' } @mods;
      $isproto{$name} = 1 if $w eq 'protocol';
      my $d;
      if ($w ne 'extension' && $type->()) {
        $d = { kind => $w, name => $name, file => $f, line => $t->[$i+1][1], at => $first, mods => [@mods], owner => owner(\@scope), pkg => $package };
        push @decl, $d;
      }
      $open = { type => $name, decl => $d, proto => $w eq 'protocol', round => 0,
                ext => $w eq 'extension' ? $name : undef, preview => (grep { $_ eq 'PreviewProvider' } @p) ? 1 : 0 };
      @mods = (); $i = $k - 1; next
    }
    if ($w =~ /^(func|var|let)$/ && $type->() && $prev ne '.' && $next =~ /^`?[A-Za-z_]\w*$/) {
      my $name = plain($next); $skip{$i+1} = 1;
      if (@scope && $scope[-1]{proto}) { $needs{$scope[-1]{type}}{$name} = 1 }
      else {
        my $d = { kind => $w eq 'func' ? 'func' : 'var', name => $name, file => $f, line => $t->[$i+1][1], at => $i+1, mods => [@mods], owner => owner(\@scope), pkg => $package };
        push @decl, $d;
        $open = { decl => $d, round => 0 };
      }
      @mods = (); $i++; next
    }
    push @mods, $w if $w =~ /^(@\w+|[a-z]\w*)$/;
    @mods = () if $w eq ';' || $w eq '=';
  }
  my @pv = @preview;
  my $inpv = sub { my $i = shift; for (@pv) { return 1 if $i >= $_->[0] && $i <= $_->[1] } 0 };
  for my $k (reverse $firstdecl .. $#decl) { splice @decl, $k, 1 if $inpv->($decl[$k]{at}) }
  for my $i (0 .. $n - 1) {
    next if $skip{$i}; my $w = plain($t->[$i][0]); next unless $w =~ /^_?[A-Za-z]/;
    if (@pv && $inpv->($i)) { $pvuse{$w} = 1; next }
    push @{ $uses{$w} }, [$f, $i]; push @{ $uses{substr $w, 1} }, [$f, $i] if $w =~ /^_/;
  }
}
sub owner { my $s = shift; for (reverse @$s) { return $_->{type} if $_->{type} } '' }

my %listed;   # names in property lists: principal classes, scene delegates, …
for my $f (grep { -f } lines_of('ls-files', '--cached', '--others', '--exclude-standard', '--', '*.plist', '*.storyboard', '*.xib')) {
  open my $h, '<', $f or next; local $/; my $s = <$h>; $listed{$1} = 1 while $s =~ /(\w+)/g;
}

# --- Judge ----------------------------------------------------------------------
# Common protocols whose requirements are known: anything else in the type must be called.
my %known = map { $_ => 1 } qw(View App Scene ViewModifier Codable Decodable Encodable Equatable Hashable Identifiable Sendable
  CaseIterable Error LocalizedError CustomStringConvertible CustomDebugStringConvertible Comparable ObservableObject RawRepresentable
  ExpressibleByStringLiteral String Int Double Character NSObject AnyObject CodingKey PreviewProvider);
my %required = map { $_ => 1 } qw(body id hash encode allCases errorDescription failureReason recoverySuggestion helpAnchor description
  debugDescription rawValue stringValue intValue objectWillChange wrappedValue projectedValue callAsFunction previews
  makeUIViewController updateUIViewController makeUIView updateUIView makeNSViewController updateNSViewController makeNSView updateNSView
  makeCoordinator makeBody placeholder getSnapshot getTimeline snapshot timeline defaultValue reduce placeSubviews sizeThatFits
  transferRepresentation animatableData path);
my $system = qr/^(AppIntent|AppShortcutsProvider|AppEntity|AppEnum|EntityQuery|\w*Intent|PreviewProvider|VersionedSchema|SchemaMigrationPlan|CodingKey|XCTestCase)$/;

my @check;
for my $d (@decl) {
  my ($name, $own) = ($d->{name}, $d->{owner}); my %m = map { $_ => 1 } @{ $d->{mods} };
  next unless $all || ($added{$d->{file}} && ($added{$d->{file}}{all} || $added{$d->{file}}{$d->{line}}) && !$gone{$name});
  next if $name =~ /^_$/ || $m{override} || grep { $m{$_} } '@main', '@objc', '@objcMembers', '@IBAction', '@IBOutlet', '@_cdecl', '@UIApplicationMain', '@NSApplicationMain';
  next if $d->{pkg} && ($m{public} || $m{open});
  next if $pvuse{$name} && $name =~ /preview|harness|fixture|mock|sample/i;   # helpers written for previews
  next if $listed{$name} || $name =~ /^build[A-Z]/ && $d->{kind} eq 'func';
  my %a = %{ $adopts{$d->{kind} =~ /^(func|var)$/ ? $own : $name} // {} };
  next if grep { $_ =~ $system } keys %a;
  if ($d->{kind} =~ /^(func|var)$/ && $own ne '') {
    next if $required{$name};
    next if $d->{kind} eq 'var' && grep { $a{$_} } qw(Codable Decodable Encodable @Model);
    # Requirements of the project's own protocols, followed up the inheritance chain.
    my (@q, %seen, $req, @foreign) = ($isproto{$own} ? ($own, keys %a) : keys %a);
    while (defined(my $p = shift @q)) {
      next if $seen{$p}++;
      $req = 1 if $needs{$p}{$name};
      if ($isproto{$p}) { push @q, keys %{ $adopts{$p} // {} } }
      elsif ($adopts{$p} || grep { $_->{name} eq $p } @decl) { push @q, keys %{ $adopts{$p} // {} } }   # superclass
      elsif (!$known{$p} && $p ne '@Model') { push @foreign, $p }
    }
    next if $req;
    $d->{maybe} = join ', ', sort @foreign if @foreign;
  }
  push @check, $d;
}

# Code used only by unused code is unused too, so repeat until nothing changes.
my %dead; my $again = 1;
while ($again) {
  $again = 0;
  for my $d (grep { !$dead{$_} } @check) {
    my @own = [$d->{file}, $d->{at}, $d->{to} // $d->{at}];
    push @own, @{ $extbody{$d->{name}} // [] } if $d->{kind} !~ /^(func|var)$/;
    push @own, map { my $x = $_; ([$x->{file}, $x->{at}, $x->{to} // $x->{at}], $x->{kind} =~ /^(func|var)$/ ? () : @{ $extbody{$x->{name}} // [] }) } grep { $dead{$_} && !$_->{maybe} } @check;
    my $used = 0;
    USE: for my $u (@{ $uses{$d->{name}} // [] }) {
      for (@own) { next USE if $u->[0] eq $_->[0] && $u->[1] >= $_->[1] && $u->[1] <= $_->[2] }
      $used = 1; last;
    }
    unless ($used) { $dead{$d} = 1; $again = 1 }
  }
}
my %deadtype = map { $_->{name} => 1 } grep { $dead{$_} && $_->{kind} !~ /^(func|var)$/ } @check;
my ($no, $maybe) = (0, 0);
for my $d (sort { !!$a->{maybe} <=> !!$b->{maybe} || $a->{file} cmp $b->{file} || $a->{line} <=> $b->{line} } grep { $dead{$_} } @check) {
  next if $deadtype{$d->{owner}};   # the type's own line covers its members
  my $what = "$d->{kind} " . ($d->{owner} ne '' ? "$d->{owner}." : '') . $d->{name};
  if ($d->{maybe}) { $maybe++; print "MAYBE\t$what\t$d->{file}:$d->{line}\t$d->{maybe} may call it\n" }
  else { $no++; print "NOT-WIRED\t$what\t$d->{file}:$d->{line}\t", ($testuse{$d->{name}} ? 'only tests use it' : $pvuse{$d->{name}} ? 'only previews use it' : 'nothing uses it'), "\n" }
}
printf "%d %s checked: %d not wired, %d to look at.\n", scalar @check, $all ? 'declarations' : 'new declarations', $no, $maybe;
exit($no ? 1 : 0);
PERL
