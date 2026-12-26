use x11rb::{
    errors::ReplyError,
    protocol::xproto::{Atom, ConnectionExt as _, PropMode, Window},
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

pub fn color_title_bar(window: Window, dark: bool) {
    if let Ok((connection, _)) = RustConnection::connect(None) {
        change(&connection, window, dark).ok();
    }
}

fn atom(connection: &RustConnection, name: &[u8]) -> Result<Atom, ReplyError> {
    Ok(connection.intern_atom(false, name)?.reply()?.atom)
}

fn change(connection: &RustConnection, window: Window, dark: bool) -> Result<(), ReplyError> {
    let (property, text) = (atom(connection, b"_GTK_THEME_VARIANT")?, atom(connection, b"UTF8_STRING")?);
    let variant: &[u8] = if dark { b"dark" } else { b"light" };
    connection.change_property8(PropMode::REPLACE, window, property, text, variant)?.check()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;
    use x11rb::{
        connection::Connection,
        protocol::xproto::{CreateWindowAux, WindowClass},
    };

    #[test]
    #[ignore = "requires a private X11 server and GPUI_TEST_ISOLATED_DISPLAY=$DISPLAY"]
    fn a_window_names_the_look_of_its_title_bar() {
        assert_eq!(env::var("GPUI_TEST_ISOLATED_DISPLAY").unwrap(), env::var("DISPLAY").unwrap());
        let (connection, screen) = RustConnection::connect(None).unwrap();
        let (window, root) = (connection.generate_id().unwrap(), connection.setup().roots[screen].root);
        connection.create_window(0, window, root, 0, 0, 10, 10, 0, WindowClass::INPUT_OUTPUT, 0, &CreateWindowAux::new()).unwrap().check().unwrap();
        let (property, text) = (atom(&connection, b"_GTK_THEME_VARIANT").unwrap(), atom(&connection, b"UTF8_STRING").unwrap());
        for (dark, variant) in [(true, b"dark".as_slice()), (false, b"light")] {
            color_title_bar(window, dark);
            assert_eq!(connection.get_property(false, window, property, text, 0, 8).unwrap().reply().unwrap().value, variant);
        }
    }
}
