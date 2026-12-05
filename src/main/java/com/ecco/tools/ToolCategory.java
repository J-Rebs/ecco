package com.ecco.tools;

/**
 * Functional domain of a {@link Tool}, used by {@link ToolRouter} so small
 * local models only receive tool schemas relevant to the user's current turn.
 */
public enum ToolCategory {
    /** Local project files, directories, and shallow code indexing. */
    WORKSPACE,
    /** Open-source web search and clean URL/RSS text fetching. */
    WEB,
    /** Driving routes, highway mileage, compass geometry, and corridor pass conditions. */
    NAVIGATION,
    /** Live weather forecasts and historical seasonal/monthly climate data. */
    WEATHER,
    /** General terminal shell execution and custom command plugins. */
    SYSTEM
}
