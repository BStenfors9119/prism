#!/usr/bin/env bash

TESTS_FAILED=$(cargo test |& grep 'error: ')

if [ -n "$TESTS_FAILED" ]; then
    echo "FALSE"
else
    echo "TRUE"
fi