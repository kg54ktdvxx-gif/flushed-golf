// MARK: - InputValidation.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Input validation utilities for hardening service boundaries
//
// NOTE: This file re-exports InputValidation from FlushedGolfCore.
// The actual implementation is in FlushedGolfCore/Sources/FlushedGolfCore/Utilities/InputValidation.swift
//
// This ensures FlushedGolfApp can continue using InputValidation types without breaking existing code,
// while the canonical implementation lives in FlushedGolfCore where CoreML services can access it.

#if os(iOS)
    import FlushedGolfCore

    // Re-export all InputValidation types from FlushedGolfCore
    public typealias ValidationError = FlushedGolfCore.ValidationError
    public typealias VideoValidation = FlushedGolfCore.VideoValidation
    public typealias PixelBufferValidation = FlushedGolfCore.PixelBufferValidation
    public typealias FrameValidation = FlushedGolfCore.FrameValidation
    public typealias DeviceValidation = FlushedGolfCore.DeviceValidation
    public typealias SafeConversion = FlushedGolfCore.SafeConversion
#endif
