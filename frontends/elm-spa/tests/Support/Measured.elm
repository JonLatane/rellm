module Support.Measured exposing (at)

{-| What the browser answers when `owner` has asked where its elements are (`Ports.elementsMeasured`).
-}

import Json.Encode as Encode


at : String -> List ( String, ( Float, Float ) ) -> Encode.Value
at owner places =
    Encode.object
        [ ( "owner", Encode.string owner )
        , ( "results"
          , Encode.list
                (\( key, ( x, y ) ) ->
                    Encode.object
                        [ ( "key", Encode.string key )
                        , ( "x", Encode.float x )
                        , ( "y", Encode.float y )
                        , ( "width", Encode.float 100 )
                        , ( "height", Encode.float 50 )
                        ]
                )
                places
          )
        ]
