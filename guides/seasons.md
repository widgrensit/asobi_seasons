# Seasons

A season is a wall-clock window across the whole deployment.

```
name       what to call it
starts_at  millisecond epoch
ends_at    millisecond epoch
status     upcoming -> active -> ended, moved by the manager
config     a JSONB bag your game reads however it likes
ranked     a JSONB bag, ditto
rewards    a JSONB bag, ditto
```

It is the other clock to asobi's [phases](https://github.com/widgrensit/asobi/blob/main/guides/phases.md),
which are per-session and authored in the game script. The two do not
interact: a phase starts and ends with one match, a season is shared by all of
them.

Seasons are a server-side primitive. There is no Lua binding, no WebSocket
event and no REST endpoint - you schedule a season and read it from Erlang
game logic. To surface one to players, put it in the state you already send.

## Scheduling one

```erlang
Now = erlang:system_time(millisecond),
{ok, Season} = asobi_seasons:schedule(#{
    name => ~"Spring Ladder",
    starts_at => Now,
    ends_at => Now + 14 * 24 * 60 * 60 * 1000,
    config => #{theme => ~"spring"},
    rewards => #{top10 => ~"gold_frame"}
}).
```

`status` defaults to `upcoming` and the manager activates it when the clock
reaches `starts_at`, so scheduling a season a month out is one call made now.
Pass `status => ~"active"` only to start one immediately.

`ends_at` must be after `starts_at`. An inverted window would be activated and
ended by the same tick, so `current/0` could never see it, and it is rejected
rather than silently accepted.

Where you make that call differs by deployment:

**Cloud.** The per-project database is provisioned for you. Open a console
against your project (`console.asobi.dev`), or run the snippet from a release
remote shell attached to your project's node.

**Self-hosted.** Point `ASOBI_*` at your Postgres, apply migrations
(`rebar3 kura migrate`), then call it from your release's remote shell.

## Reading one

```erlang
case asobi_seasons:current() of
    {ok, #{name := Name, rewards := Rewards}} ->
        {ranked, Name, Rewards};
    {error, no_active_season} ->
        casual
end.
```

| Call | Answers |
|---|---|
| `current/0` | the active season, or `{error, no_active_season}` |
| `config/1` | one key from the active season's `config`, or `undefined` |
| `upcoming/0` | scheduled seasons, soonest first |
| `history/0`, `history/1` | ended seasons, most recent first (20 by default) |
| `time_remaining/0` | milliseconds left, or `infinity` with none active |

`time_remaining/0` answers `infinity` rather than an error because the caller
is normally gating a countdown: with no season running, nothing is running
out.

Nothing stops two seasons overlapping - the table has no exclusion constraint,
and asobi's migration is not this package's to add one to - so `current/0`
answers the first row Postgres returns. Overlapping seasons are an operator
error, not a supported configuration.

## The manager

`asobi_seasons_manager` is a `gen_server` supervised by asobi, through
`asobi_seasons_extension:sup/0`. Once a minute it calls
`asobi_seasons:advance/0`, which:

1. flips every `upcoming` season whose `starts_at` has passed to `active`,
2. flips every `active` season whose `ends_at` has passed to `ended`,

and logs `season_activated` / `season_ended` with the season's name. Both
steps filter on time in SQL, so a tick where nothing transitions reads no
rows, and a second tick past the same boundary moves nothing.

The interval is `{asobi_seasons, check_interval_ms}`:

```erlang
{asobi_seasons, [{check_interval_ms, 60000}]}
```

A season boundary is a wall-clock event measured in days, so polling faster
buys nothing. What it costs is precision: a season becomes active up to one
interval after `starts_at`. If a launch has to land on the second, schedule it
`active` at the moment you want it.

`asobi_seasons_manager:check_now/0` advances immediately and returns what
moved - for an operator who does not want to wait out the tick.

## Checkpoint

1. Schedule a season with `status => ~"active"` and an `ends_at` a minute out.
2. `asobi_seasons:current()` returns `{ok, Season}` and `time_remaining/0`
   counts down.
3. Wait past `ends_at`; within a minute the manager logs `season_ended` and
   `current/0` returns `{error, no_active_season}`.

If step 2 answers `{error, no_active_season}` immediately, the row is
`upcoming` rather than `active` - the manager has not ticked yet. Call
`asobi_seasons_manager:check_now()`.
