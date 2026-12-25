-module(asobi_seasons_manager).
-moduledoc """
The clock. Calls `asobi_seasons:advance/0` on an interval and nothing else.

All the lifecycle logic is in `m:asobi_seasons`, so this process holds no
state worth losing and a restart costs one skipped tick at most. The interval
is `{asobi_seasons, check_interval_ms}`, default one minute: a season boundary
is a wall-clock event measured in days, so polling faster buys nothing and
polling is simpler than scheduling a timer per row.

It is supervised by asobi, through `asobi_seasons_extension:sup/0`. This
application has no `mod`, so there is nowhere else it could be started.
""".
-behaviour(gen_server).

-export([start_link/0, check_now/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-define(DEFAULT_INTERVAL_MS, 60000).

-doc false.
-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Advance now and return what moved. For operators and tests; the tick does not wait.".
-spec check_now() -> asobi_seasons:transitions().
check_now() ->
    gen_server:call(?MODULE, check_now, 30000).

-doc false.
-spec init([]) -> {ok, #{interval := pos_integer()}}.
init([]) ->
    Interval = application:get_env(asobi_seasons, check_interval_ms, ?DEFAULT_INTERVAL_MS),
    _ = erlang:send_after(Interval, self(), check_seasons),
    {ok, #{interval => Interval}}.

-doc false.
-spec handle_call(term(), gen_server:from(), map()) -> {reply, term(), map()}.
handle_call(check_now, _From, State) ->
    {reply, asobi_seasons:advance(), State};
handle_call(_Request, _From, State) ->
    {reply, {error, unknown_request}, State}.

-doc false.
-spec handle_cast(term(), map()) -> {noreply, map()}.
handle_cast(_Msg, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), map()) -> {noreply, map()}.
handle_info(check_seasons, #{interval := Interval} = State) ->
    _ = asobi_seasons:advance(),
    _ = erlang:send_after(Interval, self(), check_seasons),
    {noreply, State};
handle_info(_Info, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), map()) -> ok.
terminate(_Reason, _State) ->
    ok.
