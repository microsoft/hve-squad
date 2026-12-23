// Copyright (c) Microsoft Corporation.
// Licensed under the MIT license.
import { jQueryFactory } from "jquery/factory";
import { JSDOM } from "jsdom";

export function load(html) {
  return jQueryFactory(new JSDOM(html).window);
}
