-module(asobi_season).
-moduledoc """
A named, dated window shared by every session in a deployment.

A season is data, not code: one row with a name, a start, an end and three
JSONB bags (`config`, `ranked`, `rewards`) the game reads however it likes.
The background manager moves `status` through `upcoming -> active -> ended` by
wall clock and touches nothing else.

`starts_at` and `ends_at` are **millisecond epochs**, not timestamps. That is
what the column has carried since asobi created it, and changing the type
would rewrite applied history.

## The table asobi created

`seasons` belongs to this extension - `asobi_seasons_extension:owns/0` says so
- but the `CREATE TABLE` lives in asobi's `m20260412172429_update_schema`,
which has run against live databases and shares a file with a table core kept.
So this application ships a schema and no migration. See the README.
""".
-behaviour(kura_schema).

-include_lib("kura/include/kura.hrl").

-export([table/0, fields/0, indexes/0, generate_id/0]).
-export([changeset/2, statuses/0]).

-doc """
The three statuses the manager moves a season through, in order.

```erlang
1> asobi_season:statuses().
[<<"upcoming">>,<<"active">>,<<"ended">>]
```
""".
-spec statuses() -> [binary(), ...].
statuses() -> [~"upcoming", ~"active", ~"ended"].

-doc false.
-spec table() -> binary().
table() -> ~"seasons".

-doc false.
-spec fields() -> [#kura_field{}].
fields() ->
    [
        #kura_field{name = id, type = uuid, primary_key = true, nullable = false},
        #kura_field{name = name, type = string, nullable = false},
        #kura_field{name = starts_at, type = bigint, nullable = false},
        #kura_field{name = ends_at, type = bigint, nullable = false},
        #kura_field{name = status, type = string, default = ~"upcoming"},
        #kura_field{name = config, type = jsonb, default = #{}},
        #kura_field{name = ranked, type = jsonb, default = #{}},
        #kura_field{name = rewards, type = jsonb, default = #{}},
        #kura_field{name = inserted_at, type = utc_datetime, nullable = false}
    ].

-doc false.
-spec indexes() -> [{[atom()], map()}].
indexes() ->
    [
        {[status], #{}},
        {[starts_at], #{}},
        {[ends_at], #{}}
    ].

-doc false.
-spec generate_id() -> binary().
generate_id() -> asobi_id:generate().

-doc """
Cast and validate a season.

`ends_at =< starts_at` is rejected. The manager reads both against the same
clock, so an inverted window would be activated and ended by one tick and
`asobi_seasons:current/0` would never see it.
""".
-spec changeset(map(), map()) -> #kura_changeset{}.
changeset(Data, Params) ->
    CS0 = kura_changeset:cast(?MODULE, Data, Params, [
        name, starts_at, ends_at, status, config, ranked, rewards
    ]),
    CS1 = kura_changeset:validate_required(CS0, [name, starts_at, ends_at]),
    CS2 = kura_changeset:validate_length(CS1, name, [{min, 1}, {max, 128}]),
    CS3 = kura_changeset:validate_inclusion(CS2, status, statuses()),
    validate_window(CS3).

validate_window(CS) ->
    StartsAt = kura_changeset:get_field(CS, starts_at, undefined),
    EndsAt = kura_changeset:get_field(CS, ends_at, undefined),
    case is_integer(StartsAt) andalso is_integer(EndsAt) andalso EndsAt =< StartsAt of
        true -> kura_changeset:add_error(CS, ends_at, ~"must be after starts_at");
        false -> CS
    end.
