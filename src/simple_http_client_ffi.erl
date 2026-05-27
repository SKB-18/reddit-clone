-module(simple_http_client_ffi).
-export([binary_option/0, active_false/0, tcp_connect_wrapper/3, tcp_send_wrapper/2, tcp_recv_wrapper/3, tcp_close_wrapper/1]).

binary_option() ->
    binary.

active_false() ->
    {active, false}.

%% Wrapper for gen_tcp:connect that returns proper Gleam Result
tcp_connect_wrapper(Host, Port, Options) ->
    case gen_tcp:connect(Host, Port, Options) of
        {ok, Socket} -> {ok, Socket};
        {error, _Reason} -> {error, <<"Connection failed">>}
    end.

%% Wrapper for gen_tcp:send that returns proper Gleam Result
tcp_send_wrapper(Socket, Data) ->
    case gen_tcp:send(Socket, Data) of
        ok -> {ok, nil};
        {error, _Reason} -> {error, <<"Send failed">>}
    end.

%% Wrapper for gen_tcp:recv that returns proper Gleam Result
tcp_recv_wrapper(Socket, Length, Timeout) ->
    case gen_tcp:recv(Socket, Length, Timeout) of
        {ok, Data} -> {ok, Data};
        {error, _Reason} -> {error, <<"Receive failed">>}
    end.

%% Wrapper for gen_tcp:close that returns proper Gleam Result
tcp_close_wrapper(Socket) ->
    case gen_tcp:close(Socket) of
        ok -> {ok, nil};
        {error, _Reason} -> {error, <<"Close failed">>}
    end.
