package com.ecco.tools;

/**
 * Functional domain of a {@link Tool}, used by {@link ToolRouter} so small
 * local models only receive tool schemas relevant to the user's current turn.
 */
public enum ToolCategory {
    /** Local project files, directories, and shallow code indexing. */
    WORKSPACE,
    /** Open-source web search and clean URL text fetching. */
    WEB,
    /** Live weather forecasts and historical seasonal/monthly climate data. */
    WEATHER,
    /** General terminal shell execution and custom command plugins. */
    SYSTEM
}
