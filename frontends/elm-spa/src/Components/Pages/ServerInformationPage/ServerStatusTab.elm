module Components.Pages.ServerInformationPage.ServerStatusTab exposing (Model, Msg(..), activated, failureTitle, init, kindLabel, occurrencesLabel, update, view)

{-| The Status tab of `Components.Pages.ServerInformationPage`, for admins only: the panics and errors the server recorded
(`GetServerFailures`), each saying whether it came from the API, the website, a background job or the server's own tasks.

Like `ClusterTab`, whose doc explains why, the page dispatches `activated` whenever its connection to the server may have
changed while this tab is open; it only fetches when nothing has been loaded yet.

The words here are the native apps' too (`ServerFailures` in both cores).

-}

import Components.Pages.ServerInformationPage.Common as Common
import Effect exposing (Effect)
import Grpc
import Html exposing (Html, button, code, div, li, p, span, text, ul)
import Html.Attributes exposing (class, classList, disabled)
import Html.Events exposing (onClick)
import Proto.Rellm exposing (GetServerFailuresResponse, ServerFailure)
import Proto.Rellm.Rellm as Rellm
import Proto.Rellm.ServerFailureKind exposing (ServerFailureKind(..))
import Proto.Rellm.ServerFailureSource exposing (ServerFailureSource(..))
import Shared
import Shared.AccountsPanel as AccountsPanel
import Shared.AccountsPanel.RellmServers as RellmServers
import Shared.Conversions exposing (int64ToInt, timestampToPosix)
import Shared.Time as SharedTime
import Task



-- MODEL


type alias Model =
    { response : Maybe GetServerFailuresResponse
    , fetching : Maybe Request
    , error : Maybe String
    }


{-| Whom the failures are asked of (the host), and as which of its users. An answer for another one than the request under way
is dropped: a page for another server may have taken this one's place, and is handed its answers.
-}
type alias Request =
    ( String, String )


type Msg
    = Activated
    | RefreshClicked
    | GotFailures Request (Result Grpc.Error ( Maybe AccountsPanel.Msg, GetServerFailuresResponse ))


init : Model
init =
    { response = Nothing, fetching = Nothing, error = Nothing }


activated : Msg
activated =
    Activated



-- UPDATE


update : Shared.Model -> String -> Msg -> Model -> ( Model, Effect Msg )
update shared targetHost msg model =
    case msg of
        Activated ->
            if model.response == Nothing then
                fetch shared targetHost model

            else
                ( model, Effect.none )

        RefreshClicked ->
            fetch shared targetHost model

        GotFailures request (Ok ( maybeAccountsPanelMsg, response )) ->
            ( if model.fetching == Just request then
                { model | response = Just response, fetching = Nothing, error = Nothing }

              else
                model
            , Common.accountsPanelEffect maybeAccountsPanelMsg
            )

        GotFailures request (Err err) ->
            ( if model.fetching == Just request then
                { model | fetching = Nothing, error = Just (errorText err) }

              else
                model
            , Effect.none
            )


fetch : Shared.Model -> String -> Model -> ( Model, Effect Msg )
fetch shared targetHost model =
    case Common.adminAccountFor shared targetHost |> Maybe.map (\account -> ( targetHost, account.userId )) of
        Just (( _, userId ) as request) ->
            if model.fetching == Just request then
                ( model, Effect.none )

            else
                ( { model | fetching = Just request }
                , AccountsPanel.performWithAccountServer shared.accounts
                    ( Just userId, targetHost )
                    (\server token ->
                        Grpc.new Rellm.getServerFailures { limit = Nothing }
                            |> Grpc.setHost (RellmServers.rellmServerUrl server)
                            |> RellmServers.withAccessToken (Just token)
                            |> Grpc.toTask
                    )
                    |> Task.attempt (GotFailures request)
                    |> Effect.fromCmd
                )

        Nothing ->
            ( model, Effect.none )


errorText : Grpc.Error -> String
errorText err =
    case err of
        Grpc.BadStatus { status } ->
            if status == Grpc.Unimplemented then
                "This server doesn't record its failures yet -- it may need to be updated."

            else
                AccountsPanel.grpcErrorToString err

        _ ->
            AccountsPanel.grpcErrorToString err



-- VIEW


view : SharedTime.Model -> Model -> Html Msg
view time model =
    div [ class "server-details-tab-content server-status" ]
        [ div [ class "server-status-header" ]
            [ p [] [ text "Panics and errors this server recorded in the last 30 days." ]
            , button [ class "server-details-rename-button", disabled (model.fetching /= Nothing), onClick RefreshClicked ]
                [ text
                    (if model.fetching /= Nothing then
                        "Loading…"

                     else
                        "Refresh"
                    )
                ]
            ]
        , case model.error of
            Just error ->
                p [ class "server-status-error" ] [ text error ]

            Nothing ->
                text ""
        , case model.response of
            Just response ->
                failuresView time response

            Nothing ->
                text ""
        ]


failuresView : SharedTime.Model -> GetServerFailuresResponse -> Html Msg
failuresView time response =
    if List.isEmpty response.failures then
        p [] [ text "No panics or errors." ]

    else
        div []
            [ ul [ class "server-status-failures" ] (List.map (failureView time) response.failures)
            , if response.hasMore then
                p [] [ text ("Only the latest " ++ String.fromInt (List.length response.failures) ++ " are shown.") ]

              else
                text ""
            ]


failureView : SharedTime.Model -> ServerFailure -> Html Msg
failureView time failure =
    li [ class "server-status-failure" ]
        [ div [ class "server-status-failure-title" ]
            [ span [ classList [ ( "server-status-kind", True ), ( "is-panic", failure.kind == SERVERFAILUREPANIC ) ] ] [ text (kindLabel failure.kind) ]
            , text (failureTitle failure)
            ]
        , code [] [ text failure.message ]
        , div [ class "server-status-failure-details" ]
            (List.map (\detail -> span [] [ text detail ])
                (List.filter ((/=) "")
                    [ occurrencesLabel (int64ToInt failure.occurrences)
                    , failure.lastAt |> Maybe.map (\at -> "Last: " ++ SharedTime.formatMoment time (timestampToPosix at)) |> Maybe.withDefault ""
                    , if int64ToInt failure.occurrences > 1 then
                        failure.firstAt |> Maybe.map (\at -> "First: " ++ SharedTime.formatMoment time (timestampToPosix at)) |> Maybe.withDefault ""

                      else
                        ""
                    , failure.location
                    , if failure.serverVersion == "" then
                        ""

                      else
                        "v" ++ failure.serverVersion
                    ]
                )
            )
        ]


kindLabel : ServerFailureKind -> String
kindLabel kind =
    case kind of
        SERVERFAILUREPANIC ->
            "Panic"

        _ ->
            "Error"


{-| Where it failed: "Website: GET /posts", "Background Job: sync\_sources".
-}
failureTitle : ServerFailure -> String
failureTitle failure =
    if failure.component == "" then
        sourceLabel failure.source

    else
        sourceLabel failure.source ++ ": " ++ failure.component


sourceLabel : ServerFailureSource -> String
sourceLabel source =
    case source of
        SERVERFAILURERPC ->
            "API"

        SERVERFAILUREWEB ->
            "Website"

        SERVERFAILUREBACKGROUNDJOB ->
            "Background Job"

        SERVERFAILURESERVERTASK ->
            "Server Task"

        _ ->
            "Server"


occurrencesLabel : Int -> String
occurrencesLabel occurrences =
    if occurrences == 1 then
        "Once"

    else
        String.fromInt occurrences ++ " times"
