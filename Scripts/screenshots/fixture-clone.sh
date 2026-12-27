#!/bin/bash
# fixture-clone.sh <root> <commit>
#
# Makes the clone the app would keep of the sample's octo/server, so that
# *Definition and usages* has files to look through without an account.
#
# The sample's commit is made up, and git names a commit by its contents,
# so none can be made with that name. `git replace` says that asking for
# the one means the other.
#
# The line numbers are the ones the sample's patches carry.
set -euo pipefail
ROOT="$1"
COMMIT="$2"
STORE="$ROOT/octo/server/repo.git"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/src/Filter" "$WORK/src/Session" "$WORK/tests/Filter"

cat > "$WORK/src/Filter/Filter.php" <<'PHP'
<?php

namespace Octo\Server\Filter;

interface Filter
{
    public function matches(array $row): bool;
}
PHP

cat > "$WORK/src/Filter/UserFilter.php" <<'PHP'
<?php

namespace Octo\Server\Filter;

use Octo\Server\Attribute\ModuleId;

class UserFilter implements Filter {
#[ModuleId(_system_module_id_)]
    /**
     * The login this filter matches, and the teams it falls back
     * to for a review asked of a team rather than of a person.
     */
    public string $login = '';
    private array $teams = [];

    public function matches(array $row): bool
    {
        if (strcasecmp($row['login'], $this->login) === 0) {
            return true;
        }

        // A review asked of a team names the team, not
        // the person, so the teams have to be checked too.
        foreach ($this->teams as $team) {
            if (in_array($row['login'], $team->members(), true)) {
                return true;
            }
        }

        return false;
    }
    public function withTeams(array $teams): self
    {
        $copy = clone $this;
        $copy->teams = $teams;

        return $copy;
    }
}
PHP

cat > "$WORK/src/Filter/SessionFilter.php" <<'PHP'
<?php

namespace Octo\Server\Filter;

use Octo\Server\Clock\Clock;
use Octo\Server\Clock\SystemClock;

/** Sessions by their id. */
final class SessionFilter
    implements Filter
{
    public string $id = '';
    public string $data = '';
    private ?Clock $clock = null;

    public function matches(array $row): bool
    {
        if (!isset($row['id'])) {
            return false;
        }

        // Compare as strings: the column is a char(36)
        // and PHP would otherwise read '0e123' as a float.
        if ((string) $row['id'] !== $this->id) {
            return false;
        }

        return $this->notExpired($row);
    }
}
PHP

cat > "$WORK/src/Filter/SessionIdFilter.php" <<'PHP'
<?php

namespace Octo\Server\Filter;

/**
 * Sessions by the number the old table gave them.
 */
final class SessionIdFilter implements Filter
{
    public function __construct(private string $id)
    {
    }

    public function matches(array $row): bool
    {
        return $row['id'] === $this->id;
    }
}
PHP

cat > "$WORK/src/Session/SessionList.php" <<'PHP'
<?php

namespace Octo\Server\Session;

use Octo\Server\Filter\Filter;

final class SessionList
{
    /** @param Filter[] $filters */
    public function __construct(private array $filters)
    {
    }

    public function accepts(array $row): bool
    {
        foreach ($this->filters as $filter) {
            if (!$filter->matches($row)) {
                return false;
            }
        }

        return true;
    }
}
PHP

cat > "$WORK/tests/Filter/UserFilterTest.php" <<'PHP'
<?php

namespace Octo\Server\Tests\Filter;

use Octo\Server\Filter\UserFilter;

final class UserFilterTest extends TestCase
{
    public function testLoginIgnoresCase(): void
    {
        $filter = new UserFilter();
        $filter->login = 'Mira';

        self::assertTrue($filter->matches(['login' => 'mira']));
        self::assertFalse($filter->matches(['login' => 'arun']));
    }
}
PHP

git -C "$WORK" init --quiet
git -C "$WORK" add .
git -C "$WORK" -c user.name=mira -c user.email=mira@example.com -c commit.gpgsign=false \
  commit --quiet -m "The sample's files"
rm -rf "$STORE"
mkdir -p "$(dirname "$STORE")"
git clone --quiet --bare "$WORK" "$STORE"
git -C "$STORE" update-ref "refs/replace/$COMMIT" HEAD
