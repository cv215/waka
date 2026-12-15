package com.waka.geo;

/** A maps service that gives the three kinds of road answers: lengths for the prices, pickup times, and drawn shapes. */
public interface RoadProvider extends RouteDistanceProvider, PickupTimeProvider, RoutePathProvider { }
