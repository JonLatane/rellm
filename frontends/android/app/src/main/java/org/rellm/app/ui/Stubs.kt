package org.rellm.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import org.rellm.app.AppModel
import org.rellm.core.accounts.AccountBook

@Composable fun TabContent(tab: AppTab) { Box(Modifier.fillMaxSize(), Alignment.Center) { Text(tab.title) } }
@Composable fun RouteContent(route: Route) { Box(Modifier.fillMaxSize(), Alignment.Center) { Text(route.toString()) } }
@Composable fun Panels(model: AppModel) {}
@Composable fun AccountsMenuIcon(book: AccountBook, model: AppModel) {}
