# asobi_seasons

Wall-clock seasons for [asobi](https://github.com/widgrensit/asobi), and the
first subsystem extracted **out of** core into an `asobi_extension`.

A season is a named, dated window shared by every match and world in a
deployment - a fortnight of ranked play, a themed event. A background manager
checks the clock once a minute and moves each season `upcoming -> active ->
ended` as its `starts_at` and `ends_at` pass. Game logic keys off the active
one:

```erlang
case asobi_seasons:current() of
    {ok, #{name := Name, rewards := Rewards}} -> {ranked, Name, Rewards};
    {error, no_active_season} -> casual
end.
```

## Install

```erlang
%% your_game/rebar.config
{deps, [
    {asobi,         {git, "https://github.com/widgrensit/asobi.git", {branch, "main"}}},
    {asobi_seasons, {git, "https://github.com/widgrensit/asobi_seasons.git", {branch, "main"}}}
]}.

{project_plugins, [{asobi, {git, "https://github.com/widgrensit/asobi.git", {branch, "main"}}}]}.

{relx, [{release, {your_game, "1.0.0"}, [your_game, asobi_seasons, asobi, sasl]}]}.
```

```sh
rebar3 asobi check
```

## Using it

- [The seasons guide](guides/seasons.md) - scheduling, reading, operations.

## What it claims

| Kind | Tokens |
|---|---|
| Tables | `seasons` |
| RPC prefix | none |
| Lua namespace | none |
| Job queue | none |

## It ships no migration, on purpose

`seasons` is owned here. The `CREATE TABLE` is **asobi's**, in
`m20260412172429_update_schema`.

Seasons used to be part of core. That migration has already run against live
databases, and it creates `zone_snapshots` in the same file - a table core
kept. Splitting it would mean rewriting applied history, which is not
something a table with rows in it permits. So the extraction moved the code
and left the history where it was, and `owns/0` is what says who the table
belongs to now.

Nothing had to be added to core to allow that.
`asobi_extension_reserved:namespaces/0` derives core's reserved table names
from core's own `kura_schema` modules, so deleting `asobi_season` from core
freed the name by itself. The suites on both sides assert it stayed free.

`asobi_repo:migration_apps/0` still lists this application. It simply has
nothing to run - discovery is by manifest, not by whether an application owns
a migration - and `asobi_seasons_SUITE` proves the table is there anyway.

The consequence to know: a deployment **without** this extension still gets an
empty `seasons` table from core's migration. Cleaning that up would mean a
destructive migration in core, which is the wrong trade for a table that costs
nothing empty.

## It declares neither rpc/0 nor lua/0

`rebar3 asobi check` warns about that, and the warning is correct: nothing can
reach an extension that declares neither.

Seasons had no Lua binding, no WebSocket event and no REST endpoint inside
core either. Inventing wire surfaces during an extraction would make the
extraction impossible to judge - the question being answered here is whether
core can shed a subsystem without behaviour changing, and adding an API is a
behaviour change. The API is Erlang, called from game modules, exactly as it
was.

Core's RPC dispatcher and Lua injector do not exist yet regardless; see the
gap list in [asobi_quests](https://github.com/widgrensit/asobi_quests).

## Development

```sh
docker compose up -d
rebar3 fmt --check && rebar3 xref && rebar3 dialyzer && rebar3 eunit && rebar3 ct
rebar3 asobi check
```

The CT suite runs against real PostgreSQL. It boots nothing: it loads `asobi`
and `asobi_seasons`, runs `kura_migrator:migrate/1` and exercises the domain,
so what it proves about migration discovery is what a release would do.

Lifecycle cases drive `asobi_seasons:advance/1` with an explicit millisecond
clock rather than sleeping past a boundary, so the suite is deterministic and
fast. The manager's own tick is exercised once, through `check_now/0`.

## Licence

[PolyForm Perimeter 1.0.1](https://polyformproject.org/licenses/perimeter/1.0.1) - source-available, non-compete. Use, modify, and self-host freely; you may not provide a product that competes with it. See [LICENSE](LICENSE).
