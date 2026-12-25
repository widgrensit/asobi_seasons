-module(asobi_seasons_extension).
-moduledoc """
What core cannot discover about this extension.

Everything else is found without a declaration: the schema by module name, the
domain module by other code calling it.

## No migration, and why

`owns/0` claims `seasons`, but this application ships **no migration for it**.
The `CREATE TABLE` is asobi's `m20260412172429_update_schema`: seasons used to
be part of core, that migration has run against live databases, and it creates
`zone_snapshots` in the same file - a table core kept. Splitting it would mean
rewriting applied history.

So ownership is declared here and the history stays where it is. Core has no
`seasons` schema any more, which is what frees the name:
`asobi_extension_reserved` derives core's reserved tables from core's schema
modules, so removing the module removed the reservation.

`migration_apps/0` still lists this application. It just has nothing to run.

## Neither `rpc/0` nor `lua/0`

`rebar3 asobi check` warns about that, correctly: nothing can reach an
extension that declares neither. Seasons had no Lua binding and no endpoint
inside core either, and inventing one during an extraction would make the
extraction impossible to judge. The API is Erlang, called from game modules.
""".
-behaviour(asobi_extension).

-export([info/0, sup/0, owns/0]).

-doc "The extension's name, `seasons`, and the contract version it implements.".
-spec info() -> asobi_extension:info().
info() ->
    #{name => seasons, extension_version => 1}.

-doc "One child: the lifecycle clock, `m:asobi_seasons_manager`.".
-spec sup() -> [supervisor:child_spec()].
sup() ->
    [
        #{
            id => asobi_seasons_manager,
            start => {asobi_seasons_manager, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [asobi_seasons_manager]
        }
    ].

-doc "The one table this extension owns: `seasons`.".
-spec owns() -> asobi_extension:owns().
owns() ->
    #{tables => [~"seasons"]}.
