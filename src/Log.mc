import Toybox.Lang;
import Toybox.System;

(:background)
module Log {
    function warn(operation as Lang.String, error as Lang.Object?) as Void {
        if (error instanceof Lang.Exception) {
            var message = error.getErrorMessage();
            if (message != null) {
                System.println("WARN " + operation + ": " + message);
                return;
            }
            System.println("WARN " + operation);
            error.printStackTrace();
        } else {
            System.println("WARN " + operation + ": " + error);
        }
    }
}
