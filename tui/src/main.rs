mod cli;
mod confirmation;
mod filter;
mod float;
mod floating_text;
mod hint;
mod logo;
mod root;
mod running_command;
mod state;
mod system_info;
mod theme;

use crate::cli::Args;
use clap::Parser;
use ratatui::{
    Terminal,
    backend::CrosstermBackend,
    crossterm::{
        ExecutableCommand,
        event::{self, DisableMouseCapture, EnableMouseCapture, Event, KeyEventKind},
        style::ResetColor,
        terminal::{EnterAlternateScreen, LeaveAlternateScreen, disable_raw_mode, enable_raw_mode},
    },
};
use running_command::NEEDS_REDRAW;
use state::AppState;
use std::{
    io::{Result, Stdout, stdout},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};

// Ensure we restore the terminal at most once
static TERMINAL_CLEANED: AtomicBool = AtomicBool::new(false);

fn cleanup_terminal(mouse_enabled: bool) {
    if TERMINAL_CLEANED.swap(true, Ordering::AcqRel) {
        return;
    }
    let _ = disable_raw_mode();
    let mut out = stdout();
    let _ = out.execute(LeaveAlternateScreen);
    if mouse_enabled {
        let _ = out.execute(DisableMouseCapture);
    }
    let _ = out.execute(ResetColor);
    let _ = out.execute(ratatui::crossterm::cursor::Show);
}

struct TerminalCleanupGuard {
    mouse: bool,
}

impl Drop for TerminalCleanupGuard {
    fn drop(&mut self) {
        cleanup_terminal(self.mouse);
    }
}

fn main() -> Result<()> {
    let args = Args::parse();
    let mut state = AppState::new(args.clone());

    stdout().execute(EnterAlternateScreen)?;
    if args.mouse {
        stdout().execute(EnableMouseCapture)?;
    }

    enable_raw_mode()?;
    let _cleanup_guard = TerminalCleanupGuard { mouse: args.mouse };

    // Ensure cleanup on panic and Ctrl-C. The terminal is restored first so the
    // default hook's panic message is printed to a usable screen.
    {
        let mouse_flag = args.mouse;
        let default_hook = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            cleanup_terminal(mouse_flag);
            default_hook(info);
        }));
    }
    {
        let mouse_flag = args.mouse;
        let _ = ctrlc::set_handler(move || {
            cleanup_terminal(mouse_flag);
            std::process::exit(130);
        });
    }

    let mut terminal = Terminal::new(CrosstermBackend::new(stdout()))?;
    terminal.clear()?;

    run(&mut terminal, &mut state)?;

    // restore terminal
    cleanup_terminal(args.mouse);

    Ok(())
}

fn run(terminal: &mut Terminal<CrosstermBackend<Stdout>>, state: &mut AppState) -> Result<()> {
    loop {
        // Redraw only when something changed: new command output, a finished
        // command, or (below) an input event.
        if NEEDS_REDRAW.swap(false, Ordering::AcqRel) {
            terminal.draw(|frame| state.draw(frame))?;
        }

        if !event::poll(Duration::from_millis(50))? {
            continue;
        }

        // It's guaranteed that the `read()` won't block when the `poll()`
        // function returns `true`
        match event::read()? {
            Event::Key(key) => {
                if key.kind != KeyEventKind::Press && key.kind != KeyEventKind::Repeat {
                    continue;
                }

                if !state.handle_key(&key) {
                    return Ok(());
                }
            }
            Event::Mouse(mouse_event) if !state.handle_mouse(&mouse_event) => {
                return Ok(());
            }
            _ => {}
        }
        NEEDS_REDRAW.store(true, Ordering::Release);
    }
}
